-- | Work out which @allow-newer@ entries a solve really needed.
module Penance.Repent.Relaxation
  ( resolveRelaxations
  )
where

import Control.Monad (unless)
import qualified Data.ByteString as BS
import Data.List (nub, sortOn)
import qualified Data.Map.Strict as Map
import Distribution.PackageDescription
  ( BuildInfo (..)
  , Dependency (..)
  , Executable (..)
  , ForeignLib (..)
  , Library (..)
  , PackageDescription (..)
  , SetupBuildInfo (..)
  , pkgName
  , pkgVersion
  )
import Distribution.Pretty (prettyShow)
import Distribution.Types.PackageName (PackageName)
import Distribution.Version (Version, VersionRange, withinRange)
import Penance.BoundRelaxation
import Penance.Component (LockComponent (..), PackageLock (..), configureLibraries, parsePackage)
import Penance.Error (throwPlanError)
import Penance.ResolvedPlan
import Penance.Sha256 (sha256HexBytes)
import Penance.Types (CompilerId)

-- | Record the relaxed bounds on each external unit, and return the entries
-- that relaxed nothing. The reader yields a package's @.cabal@ file as of the
-- solve's index state.
resolveRelaxations
  :: (String -> IO BS.ByteString)
  -> CompilerId
  -> [AllowNewer]
  -> [PackageLock scan]
  -> ResolvedPlan
  -> IO (ResolvedPlan, [AllowNewer])
resolveRelaxations readCabalFile compiler entries packages plan = do
  relaxed <- Map.traverseWithKey relaxRecipe (Map.filterWithKey (\key _ -> not (null (entriesFor key))) recipes)
  let boundsOf unit = Map.findWithDefault [] (recipeKey unit) relaxed
      used =
        [ entry
        | ((name, version, _flags), bounds) <- Map.toList relaxed
        , entry <- entries
        , allowNewerMatches name version entry
        , allowNewerDependency entry `elem` map relaxedDependency bounds
        ]
          ++ concatMap localEntries packages
  pure
    ( plan {resolvedExternalUnits = [unit {externalUnitRelaxedBounds = boundsOf unit} | unit <- resolvedExternalUnits plan]}
    , filter (`notElem` used) entries
    )
  where
    externalById = Map.fromList [(externalUnitId unit, unit) | unit <- resolvedExternalUnits plan]

    -- Nixpkgs builds a package's components together, so they share one recipe.
    recipes = Map.fromListWith (++) [(recipeKey unit, [unit]) | unit@ExternalUnit {externalUnitSource = HackageSdist {}} <- resolvedExternalUnits plan]
    recipeKey unit = (externalUnitName unit, externalUnitVersion unit, renderFlagAssignment (externalUnitFlags unit))
    entriesFor (name, version, _flags) = filter (allowNewerMatches name version) entries

    relaxRecipe key@(name, version, flags) units = do
      let identifier = prettyShow name ++ "-" ++ prettyShow version
          failure message = throwPlanError ("repent: " ++ identifier ++ ": " ++ message)
      cabalFile <- readCabalFile identifier
      let hash = sha256HexBytes cabalFile
      unless (all (maybe True (== hash) . externalUnitCabalSha256) units) $
        failure "its .cabal file is not the revision Cabal solved with"
      generic <- either failure pure (parsePackage cabalFile)
      configured <- either failure pure (configureLibraries compiler (resolvedPlatform plan) flags generic)
      let selected = externalVersions (concatMap (\unit -> externalUnitDepends unit ++ externalUnitExeDepends unit) units)
      pure
        [ RelaxedBound dependency chosen (upperBoundsOn dependency generic)
        | dependency <- sortOn prettyShow (nub (map allowNewerDependency (entriesFor key)))
        , chosen : _ <- [rejected dependency selected (declaredRanges (dependencyBuildInfos configured) configured)]
        ]

    -- Penance compiles local components against exact units, without checking
    -- bounds, so an entry for one only has to be recognised as needed.
    localEntries packageLock =
      let configured = lockDescription packageLock
          name = pkgName (package configured)
          localBuildInfos = map lockComponentBuildInfo (lockComponents packageLock)
          selected =
            externalVersions
              [ unit
              | local <- resolvedLocalComponents plan
              , localUnitPackageName local == name
              , unit <- localUnitExternalDepends local ++ localUnitExternalExeDepends local
              ]
              ++ [(pkgName other, pkgVersion other) | other <- map (package . lockDescription) packages]
       in [ entry
          | entry <- entries
          , allowNewerMatches name (pkgVersion (package configured)) entry
          , not (null (rejected (allowNewerDependency entry) selected (declaredRanges localBuildInfos configured)))
          ]

    externalVersions identifiers =
      nub
        [ (externalUnitName unit, externalUnitVersion unit)
        | identifier <- identifiers
        , Just unit <- [Map.lookup identifier externalById]
        ]

dependencyBuildInfos :: PackageDescription -> [BuildInfo]
dependencyBuildInfos configured =
  map libBuildInfo (maybe id (:) (library configured) (subLibraries configured))
    ++ map foreignLibBuildInfo (foreignLibs configured)
    ++ map buildInfo (executables configured)

declaredRanges :: [BuildInfo] -> PackageDescription -> [(PackageName, VersionRange)]
declaredRanges buildInfos configured =
  [ (name, range)
  | Dependency name range _libraries <- concatMap targetBuildDepends buildInfos ++ maybe [] setupDepends (setupBuildInfo configured)
  ]

-- | Selected versions of the dependency that some declared range rejects.
rejected :: PackageName -> [(PackageName, Version)] -> [(PackageName, VersionRange)] -> [Version]
rejected dependency selected ranges =
  [ version
  | (name, version) <- selected
  , name == dependency
  , any (\(other, range) -> other == dependency && not (withinRange version range)) ranges
  ]
