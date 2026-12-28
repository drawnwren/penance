-- | Turn a lock and the project's `.cabal` files into the components Nix builds.
--
-- The Wasm planner runs this during evaluation. `repent` runs the same code to
-- check each lock it writes.
module Penance.ProjectLowerer
  ( lowerProject
  )
where

import Control.Monad (unless, when)
import Control.Monad.Trans.Class (lift)
import Control.Monad.Trans.Except (ExceptT (..), except, runExceptT)
import qualified Data.ByteString as BS
import Data.Char (toLower)
import Data.List (nub, sort, sortOn, (\\))
import qualified Data.Map.Strict as Map
import Data.Maybe (fromMaybe)
import qualified Data.Set as Set
import Distribution.Compiler (CompilerFlavor (GHC))
import Distribution.PackageDescription
  ( BuildInfo (..)
  , Dependency (..)
  , PackageDescription (..)
  , buildType
  , hcOptions
  , pkgName
  , pkgVersion
  )
import Distribution.Parsec (simpleParsec)
import Distribution.Pretty (prettyShow)
import Distribution.System (ClassificationStrictness (Compat), Platform (..), classifyArch, classifyOS)
import Language.Haskell.Extension (Language (Haskell98))
import Penance.Backpack
  ( ComponentLinks (..)
  , IncludeRename (..)
  , Instantiation (..)
  , Provider (..)
  , componentLinks
  )
import Penance.BoundRelaxation (renderAllowNewer)
import Penance.CabalProject (CabalProject (..), parseCabalProject)
import Penance.Component
import Penance.Json (Json (..))
import qualified Penance.Json as Json
import Penance.Json.Decode
import Penance.ResolvedPlan
import Penance.Types (CompilerId (..), PenanceSchema (..), renderComponentKind, renderPenanceSchema)
import Penance.Utf8 (decodeUtf8)

data SolvedPackage = SolvedPackage
  { solvedName :: String
  , solvedVersion :: String
  , solvedPath :: FilePath
  , solvedCabalFile :: FilePath
  , solvedFlags :: [(String, Bool)]
  , solvedComponents :: [SolvedComponent]
  }

data SolvedComponent = SolvedComponent
  { solvedComponentName :: String
  , solvedUnitId :: UnitId
  , solvedDependencies :: [String]
  , solvedToolDependencies :: [String]
  , solvedExternalDepends :: [UnitId]
  , solvedExternalExeDepends :: [UnitId]
  }

-- | The reader takes a path below the project root and yields nothing for a
-- missing file.
lowerProject :: Monad m => (FilePath -> m (Maybe BS.ByteString)) -> Json -> m (Either String Json)
lowerProject readSource value = runExceptT $ do
  lock <- except (asObject "lock" value)
  schema <- except (requiredString "schema" lock)
  unless (schema == renderPenanceSchema LockSchemaV3) . except . Left $
    "this penance needs a `" ++ renderPenanceSchema LockSchemaV3 ++ "` lock, got `" ++ schema ++ "`; run `repent`"
  compiler <- except (requiredString "compiler" lock)
  indexState <- except (requiredString "indexState" lock)
  packageSetHash <- except (optionalString "packageSetHash" lock)
  platform <- except (field "platform" lock >>= decodePlatform)
  allowNewer <- except (optionalArray "allowNewer" (asString "allowNewer") lock)
  checkAllowNewer readSource allowNewer
  solved <- except (requiredArray "packages" decodePackage lock)
  instantiated <- except (requiredArray "instantiatedUnits" decodeUnitId lock)
  external <- except (field "externalUnits" lock >>= asArray "externalUnits")
  except (validateUnits solved external)
  packages <- traverse (loadPackage readSource (CompilerId compiler) platform) solved
  let plan = solvedPlan platform solved instantiated
  lowered <- except (traverse (loweredPackage plan packages) (sortOn packageNameOf packages))
  externalById <- except (sortOn fst <$> traverse (\unit -> flip (,) unit <$> unitIdOf unit) external)
  pure . Json.object $
    [ ("schema", Json.string "penance/lowered-lock/2")
    , ("compiler", Json.string compiler)
    , ("indexState", Json.string indexState)
    , ("packages", Json.array lowered)
    , ("externalUnits", Json.array (map snd externalById))
    ]
      ++ maybe [] (\hash -> [("packageSetHash", Json.string hash)]) packageSetHash

-- | The relaxed bounds in a lock are only as good as the declarations they came from.
checkAllowNewer :: Monad m => (FilePath -> m (Maybe BS.ByteString)) -> [String] -> ExceptT String m ()
checkAllowNewer readSource locked = do
  contents <- lift (readSource "cabal.project")
  declared <-
    except $ case contents of
      Nothing -> Right []
      Just bytes -> decodeUtf8 (BS.unpack bytes) >>= fmap projectAllowNewer . parseCabalProject
  when (map renderAllowNewer declared /= locked) . except . Left $
    "cabal.project: `allow-newer` changed since the last solve; run `repent`"

decodePlatform :: Json -> Either String Platform
decodePlatform value = do
  fields <- asObject "platform" value
  Platform
    <$> (classifyArch Compat <$> requiredString "arch" fields)
    <*> (classifyOS Compat <$> requiredString "os" fields)

decodePackage :: Json -> Either String SolvedPackage
decodePackage value = do
  fields <- asObject "lock package" value
  SolvedPackage
    <$> requiredString "name" fields
    <*> requiredString "version" fields
    <*> requiredString "path" fields
    <*> requiredString "cabalFile" fields
    <*> optionalBoolMap "flags" fields
    <*> requiredArray "components" decodeComponent fields

decodeComponent :: Json -> Either String SolvedComponent
decodeComponent value = do
  fields <- asObject "lock component" value
  SolvedComponent
    <$> requiredString "name" fields
    <*> (field "unitId" fields >>= decodeUnitId)
    <*> requiredArray "dependencies" (asString "dependencies") fields
    <*> requiredArray "toolDependencies" (asString "toolDependencies") fields
    <*> requiredArray "externalDepends" decodeUnitId fields
    <*> requiredArray "externalExeDepends" decodeUnitId fields

decodeUnitId :: Json -> Either String UnitId
decodeUnitId value = asString "unit id" value >>= mkUnitId

unitIdOf :: Json -> Either String String
unitIdOf value = asObject "external unit" value >>= requiredString "unitId"

-- | Every edge must lead to a locked unit, and every Hackage unit must be pinned.
validateUnits :: [SolvedPackage] -> [Json] -> Either String ()
validateUnits packages external = do
  units <- traverse (asObject "external unit") external
  identifiers <- traverse (requiredString "unitId") units
  mapM_ validateSource units
  let known = Set.fromList identifiers
      componentEdges =
        [ renderUnitId unit
        | component <- concatMap solvedComponents packages
        , unit <- solvedExternalDepends component ++ solvedExternalExeDepends component
        ]
  externalEdges <- concat <$> traverse unitEdges units
  when (Set.size known /= length identifiers) $ Left "externalUnits contains duplicate unitId values"
  case filter (`Set.notMember` known) (externalEdges ++ componentEdges) of
    missing : _ -> Left ("lock references missing external unit `" ++ missing ++ "`")
    [] -> Right ()
  where
    unitEdges fields = do
      depends <- requiredArray "depends" (asString "depends") fields
      tools <- requiredArray "exeDepends" (asString "exeDepends") fields
      holes <- field "instantiatedWith" fields >>= asObject "instantiatedWith" >>= traverse (asString "instantiatedWith" . snd)
      pure (depends ++ tools ++ holes)
    validateSource fields = do
      source <- requiredString "source" fields
      let pins = [name | name <- ["sdist", "flagHash", "nixExpression"], Just _ <- [lookup name fields]]
      case source of
        "ghc-boot" | null pins -> Right ()
        "hackage" | length pins == 3 -> Right ()
        "ghc-boot" -> Left "ghc-boot external unit must not carry Hackage fields"
        "hackage" -> Left "hackage external unit requires sdist, flagHash, and nixExpression"
        _ -> Left ("unsupported external unit source `" ++ source ++ "`")

loadPackage :: Monad m => (FilePath -> m (Maybe BS.ByteString)) -> CompilerId -> Platform -> SolvedPackage -> ExceptT String m PackageLock
loadPackage readSource compiler platform solved = do
  cabalBytes <-
    lift (readSource (solvedCabalFile solved))
      >>= maybe (failure "file not found; run `repent`") pure
  configured <- either failure pure (configurePackage compiler platform (solvedFlags solved) cabalBytes)
  let identifier = package configured
      found = (prettyShow (pkgName identifier), prettyShow (pkgVersion identifier))
      components = componentsFromDescription configured
  when (found /= (solvedName solved, solvedVersion solved)) $ stale "the package name or version"
  let names = map (renderLockComponentName . lockComponentName) components
      solvedNames = map solvedComponentName (solvedComponents solved)
  unless (null (names \\ solvedNames) && null (solvedNames \\ names)) $ stale "the set of components"
  mapM_ checkDependencies components
  classified <- lift (traverse (classifyLockComponent readSource (solvedPath solved)) components)
  pure
    PackageLock
      { lockPackagePath = solvedPath solved
      , lockCabalFile = solvedCabalFile solved
      , lockDescription = configured
      , lockComponents = classified
      }
  where
    failure message = except (Left (solvedCabalFile solved ++ ": " ++ message))
    stale what = failure (what ++ " changed since the last solve; run `repent`")
    checkDependencies component = do
      let name = renderLockComponentName (lockComponentName component)
          declared = (componentDependencies component, componentToolDependencies component)
      case [(solvedDependencies entry, solvedToolDependencies entry) | entry <- solvedComponents solved, solvedComponentName entry == name] of
        [recorded] | recorded == declared -> pure ()
        _ -> stale ("the dependencies of `" ++ name ++ "`")

solvedPlan :: Platform -> [SolvedPackage] -> [UnitId] -> ResolvedPlan
solvedPlan platform packages instantiated =
  ResolvedPlan
    { resolvedExternalUnits = []
    , resolvedLocalComponents =
        [ LocalComponentUnit
            { localUnitId = solvedUnitId component
            , localUnitPackageName = name
            , localUnitComponent = solvedComponentName component
            , localUnitExternalDepends = solvedExternalDepends component
            , localUnitExternalExeDepends = solvedExternalExeDepends component
            }
        | solved <- packages
        , Just name <- [simpleParsec (solvedName solved)]
        , component <- solvedComponents solved
        ]
    , resolvedInstantiations = instantiated
    , resolvedPlatform = platform
    , resolvedLocalFlags = Map.empty
    }

packageNameOf :: PackageLock -> String
packageNameOf = prettyShow . pkgName . package . lockDescription

loweredPackage :: ResolvedPlan -> [PackageLock] -> PackageLock -> Either String Json
loweredPackage plan packages packageLock = do
  let configured = lockDescription packageLock
      name = packageNameOf packageLock
  components <- traverse (loweredComponent plan packages name) (sortOn lockComponentName (lockComponents packageLock))
  pure . Json.object $
    [ ("name", Json.string name)
    , ("version", Json.string (prettyShow (pkgVersion (package configured))))
    , ("path", Json.string (lockPackagePath packageLock))
    , ("cabalFile", Json.string (lockCabalFile packageLock))
    , ("setupType", Json.string (prettyShow (buildType configured)))
    , ("components", Json.array components)
    ]

loweredComponent :: ResolvedPlan -> [PackageLock] -> String -> LockComponent -> Either String Json
loweredComponent plan packages packageName component = do
  planned <- localComponentPlan plan packageName (renderLockComponentName (lockComponentName component))
  links <- componentLinks plan packages component
  splices <- spliceDepends packageName component
  pure . Json.object $
    [ ("name", Json.string (renderLockComponentName (lockComponentName component)))
    , ("unitId", Json.string (renderUnitId (localUnitId planned)))
    , ("kind", Json.string (renderComponentKind (lockComponentKind component)))
    , ("sourceDirs", Json.stringArray (sort (map prettyShow (hsSourceDirs buildInfo'))))
    , ("modules", Json.stringArray (sort (lockComponentModules component)))
    , ("main", maybe Json.JsonNull Json.string (lockComponentMain component))
    , ("signatures", Json.stringArray (sort (lockComponentSignatures component)))
    , ("dependencies", Json.stringArray (componentDependencies component))
    , ("externalDepends", Json.stringArray (map renderUnitId (localUnitExternalDepends planned)))
    , ("externalExeDepends", Json.stringArray (map renderUnitId (localUnitExternalExeDepends planned)))
    , ("defaultExtensions", Json.stringArray (sort (map prettyShow (defaultExtensions buildInfo'))))
    , ("needsFullDb", Json.bool (lockComponentNeedsFullDb component))
    , ("defaultLanguage", Json.string (prettyShow (fromMaybe Haskell98 (defaultLanguage buildInfo'))))
    ]
      ++ maybe [] (\names -> [("spliceDepends", Json.stringArray names)]) splices
      ++ optionalStringArray "ghcOptions" (hcOptions GHC buildInfo')
      ++ optionalStringArray "cppOptions" (cppOptions buildInfo')
      ++ optionalStringArray "cSources" (cSources buildInfo')
      ++ optionalStringArray "includeDirs" (includeDirs buildInfo')
      ++ optionalStringArray "includes" (includes buildInfo')
      ++ optionalStringArray "installIncludes" (installIncludes buildInfo')
      ++ optionalStringArray "ccOptions" (ccOptions buildInfo')
      ++ optionalStringArray "ldOptions" (ldOptions buildInfo')
      ++ optionalStringArray "extraLibs" (extraLibs buildInfo')
      ++ optionalStringArray "extraLibDirs" (extraLibDirs buildInfo')
      ++ optionalStringArray "frameworks" (frameworks buildInfo')
      ++ optionalStringArray "extraFrameworkDirs" (extraFrameworkDirs buildInfo')
      ++ [("mixins", Json.array (map renameJson (linkRenames links))) | not (null (linkRenames links))]
      ++ [("instantiations", Json.array (map instantiationJson (linkInstantiations links))) | not (null (linkInstantiations links))]
  where
    buildInfo' = lockComponentBuildInfo component

renameJson :: IncludeRename -> Json
renameJson rename =
  Json.object
    [ ("unitId", Json.string (renameUnitId rename))
    , ( "modules"
      , Json.array
          [ Json.object [("module", Json.string original), ("as", Json.string exposed)]
          | (original, exposed) <- renameModules rename
          ]
      )
    ]

instantiationJson :: Instantiation -> Json
instantiationJson instantiation =
  Json.object
    [ ("unitId", Json.string (instantiationUnitId instantiation))
    , ("package", Json.string (instantiationPackage instantiation))
    , ("component", Json.string (instantiationComponent instantiation))
    , ("holes", Json.object [(hole, providerJson provider) | (hole, provider) <- instantiationHoles instantiation])
    ]
  where
    providerJson provider =
      Json.object
        [ ("unitId", Json.string (providerUnitId provider))
        , ("package", Json.string (providerPackage provider))
        , ("component", Json.string (providerComponent provider))
        , ("module", Json.string (providerModule provider))
        ]

-- | The packages whose code this component's splices run, if it says so. Without
-- the field, splices may run any dependency.
spliceDepends :: String -> LockComponent -> Either String (Maybe [String])
spliceDepends owner component =
  case [value | (field, value) <- customFieldsBI buildInfo', map toLower field == spliceField] of
    [] -> Right Nothing
    values -> do
      let names = nub (sort (concatMap (words . map commaToSpace) values))
      case filter (`notElem` dependencies) names of
        [] -> Right (Just names)
        unknown : _ ->
          Left
            ( owner ++ ":" ++ renderLockComponentName (lockComponentName component)
                ++ ": `" ++ spliceField ++ "` names `" ++ unknown ++ "`, which is not in build-depends"
            )
  where
    buildInfo' = lockComponentBuildInfo component
    spliceField = "x-splice-depends"
    dependencies = [prettyShow name | Dependency name _range _libraries <- targetBuildDepends buildInfo']
    commaToSpace ch = if ch == ',' then ' ' else ch

optionalStringArray :: String -> [String] -> [(String, Json)]
optionalStringArray name values =
  if null values
    then []
    else [(name, Json.stringArray values)]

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
      [] -> Left ("no solved unit for `" ++ packageName ++ ":" ++ componentName ++ "`; run `repent`")
      _ -> Left ("the lock has multiple units for `" ++ packageName ++ ":" ++ componentName ++ "`")

