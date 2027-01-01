-- | `penance.lock` records what the solver decided. Everything a `.cabal` file
-- says on its own is read again during evaluation, by the Wasm planner.
module Penance.Repent.Lock
  ( lockJson
  , externalUnitExpressionName
  )
where

import Data.List (sort, sortOn)
import qualified Data.Map.Strict as Map
import Distribution.PackageDescription (BuildType (..), PackageDescription (..), buildType, pkgName, pkgVersion)
import Distribution.Pretty (prettyShow)
import Distribution.System (Platform (..))
import Penance.BoundRelaxation (AllowNewer, renderAllowNewer)
import Penance.Component
  ( LockComponent (..)
  , LockComponentName (..)
  , PackageLock (..)
  , componentDependencies
  , componentToolDependencies
  )
import Penance.Json (Json)
import qualified Penance.Json as Json
import Penance.Repent.Recipe (flagAssignmentJson, recipeHash, relaxedBoundsField)
import Penance.ResolvedPlan
import Penance.Types
  ( CompilerId
  , IndexState
  , PenanceSchema (..)
  , ProjectPathBase (..)
  , renderCompilerId
  , renderIndexState
  , renderPenanceSchema
  , renderProjectPathBase
  )

lockJson :: CompilerId -> IndexState -> Maybe String -> [AllowNewer] -> [PackageLock] -> ResolvedPlan -> Either String Json
lockJson compiler indexState packageSetHash allowNewer packages plan = do
  packageValues <- traverse (packageJson plan) packages
  pure . Json.object $
    [ ("schema", Json.string (renderPenanceSchema LockSchemaV3))
    , ("compiler", Json.string (renderCompilerId compiler))
    , ("indexState", Json.string (renderIndexState indexState))
    , ("platform", platformJson (resolvedPlatform plan))
    , ( "project"
      , Json.object
          [ ("root", Json.string ".")
          , ("pathBase", Json.string (renderProjectPathBase ProjectRootPathBase))
          , ("cabalProject", Json.string "cabal.project")
          , ("packages", Json.array (map (Json.string . lockPackagePath) packages))
          ]
      )
    , ("packages", Json.array packageValues)
    , ("instantiatedUnits", unitIdArray (resolvedInstantiations plan))
    , ("externalUnits", Json.array (map externalUnitJson (resolvedExternalUnits plan)))
    ]
      ++ maybe [] (\hash -> [("packageSetHash", Json.string hash)]) packageSetHash
      ++ [("allowNewer", Json.stringArray (map renderAllowNewer allowNewer)) | not (null allowNewer)]

platformJson :: Platform -> Json
platformJson (Platform arch os) =
  Json.object [("arch", Json.string (prettyShow arch)), ("os", Json.string (prettyShow os))]

packageJson :: ResolvedPlan -> PackageLock -> Either String Json
packageJson plan packageLock = do
  let identifier = package (lockDescription packageLock)
      packageName = prettyShow (pkgName identifier)
  components <- traverse (componentJson plan packageName) (sortOn lockComponentName (lockComponents packageLock))
  pure . Json.object $
    [ ("name", Json.string packageName)
    , ("version", Json.string (prettyShow (pkgVersion identifier)))
    , ("path", Json.string (lockPackagePath packageLock))
    , ("cabalFile", Json.string (lockCabalFile packageLock))
    , ("flags", maybe (Json.object []) (flagAssignmentJson . renderFlagAssignment) (Map.lookup (pkgName identifier) (resolvedLocalFlags plan)))
    , ("components", Json.array components)
    ]
      ++ [ ("setupDepends", unitIdArray (sort (localUnitExternalDepends unit)))
         | buildType (lockDescription packageLock) /= Simple
         , unit <- resolvedLocalComponents plan
         , localUnitPackageName unit == pkgName identifier
         , localUnitComponent unit == "setup"
         ]

-- | The declared dependencies are the solver's input. Keeping them lets
-- evaluation notice a `.cabal` edit that needs a new solve.
componentJson :: ResolvedPlan -> String -> LockComponent -> Either String Json
componentJson plan packageName component = do
  planned <- localComponentPlan plan packageName (renderLockComponentName (lockComponentName component))
  pure . Json.object $
    [ ("name", Json.string (renderLockComponentName (lockComponentName component)))
    , ("unitId", Json.string (renderUnitId (localUnitId planned)))
    , ("dependencies", Json.stringArray (componentDependencies component))
    , ("toolDependencies", Json.stringArray (componentToolDependencies component))
    , ("externalDepends", unitIdArray (sort (localUnitExternalDepends planned)))
    , ("externalExeDepends", unitIdArray (sort (localUnitExternalExeDepends planned)))
    ]

localComponentPlan :: ResolvedPlan -> String -> String -> Either String LocalComponentUnit
localComponentPlan plan packageName componentName =
  case
      [ unit
      | unit <- resolvedLocalComponents plan
      , prettyShow (localUnitPackageName unit) == packageName
      , localUnitComponent unit == componentName
      ]
    of
      [unit] -> Right unit
      [] -> Left ("plan.json has no local unit for `" ++ packageName ++ ":" ++ componentName ++ "`")
      _ -> Left ("plan.json has multiple local units for `" ++ packageName ++ ":" ++ componentName ++ "`")

externalUnitJson :: ExternalUnit -> Json
externalUnitJson unit =
  Json.object $
    [ ("unitId", Json.string (renderUnitId (externalUnitId unit)))
    , ("name", Json.string (prettyShow (externalUnitName unit)))
    , ("version", Json.string (prettyShow (externalUnitVersion unit)))
    , ("flags", flagAssignmentJson (renderFlagAssignment (externalUnitFlags unit)))
    , ("component", maybe Json.JsonNull Json.string (externalUnitComponent unit))
    , ("style", Json.string (externalUnitStyle unit))
    , ("depends", unitIdArray (externalUnitDepends unit))
    , ("exeDepends", unitIdArray (externalUnitExeDepends unit))
    , ("instantiatedWith", unitIdMap (externalUnitInstantiatedWith unit))
    ]
      ++ case externalUnitSource unit of
        GhcBoot -> [("source", Json.string "ghc-boot")]
        HackageSdist url sha256 ->
          [ ("source", Json.string "hackage")
          , ("flagHash", Json.string (externalUnitFlagHash unit))
          , ("nixExpression", Json.string (externalUnitExpressionName unit))
          , ( "sdist"
            , Json.object
                [ ("url", Json.string (renderHackageUrl url))
                , ("sha256", Json.string (renderSdistHash sha256))
                ]
            )
          ]
            ++ relaxedBoundsField (externalUnitRelaxedBounds unit)
            ++ [("patchedCabalSha256", Json.string hash) | externalUnitPatched unit, Just hash <- [externalUnitCabalSha256 unit]]

externalUnitFlagHash :: ExternalUnit -> String
externalUnitFlagHash unit =
  recipeHash (renderFlagAssignment (externalUnitFlags unit)) (externalUnitRelaxedBounds unit)

externalUnitExpressionName :: ExternalUnit -> FilePath
externalUnitExpressionName unit =
  prettyShow (externalUnitName unit)
    ++ "-"
    ++ prettyShow (externalUnitVersion unit)
    ++ "-"
    ++ externalUnitFlagHash unit
    ++ ".nix"

unitIdArray :: [UnitId] -> Json
unitIdArray = Json.stringArray . map renderUnitId

unitIdMap :: [(String, UnitId)] -> Json
unitIdMap entries = Json.object [(name, Json.string (renderUnitId unit)) | (name, unit) <- entries]
