-- | Scoped @allow-newer@: dropping the upper bound that one package puts on one
-- dependency. `repent` uses this to record what a solve relaxed, and the bound
-- relaxer (@nix/tools/RelaxBounds.hs@) to apply it, so both see the same ranges.
--
-- Keep the imports to Cabal and base: Nix compiles this module on its own.
module Penance.BoundRelaxation
  ( AllowNewer (..)
  , parseAllowNewer
  , renderAllowNewer
  , allowNewerMatches
  , RelaxedBound (..)
  , upperBoundsOn
  , relaxBounds
  )
where

import Control.Monad (unless)
import Data.List (intercalate, nub, sortOn)
import Distribution.Compat.Lens (toListOf)
import Distribution.PackageDescription
  ( Dependency (..)
  , GenericPackageDescription
  , PackageIdentifier (..)
  )
import Distribution.PackageDescription.Configuration (transformAllBuildDepends)
import Distribution.Parsec (simpleParsec)
import Distribution.Pretty (prettyShow)
import qualified Distribution.Types.BuildInfo.Lens as L
import qualified Distribution.Types.GenericPackageDescription.Lens as L
import qualified Distribution.Types.PackageDescription.Lens as L
import Distribution.Types.PackageName (PackageName)
import qualified Distribution.Types.SetupBuildInfo.Lens as L
import Distribution.Version (Version, VersionRange, nullVersion, removeUpperBound)

-- | @package:dependency@ or @package-version:dependency@.
data AllowNewer = AllowNewer
  { allowNewerPackage :: PackageName
  , allowNewerVersion :: Maybe Version
  , allowNewerDependency :: PackageName
  }
  deriving (Eq, Ord, Show)

parseAllowNewer :: String -> Either String AllowNewer
parseAllowNewer value =
  case break (== ':') value of
    (scope, ':' : subject)
      | Just (PackageIdentifier name version) <- simpleParsec scope
      , Just dependency <- simpleParsec subject ->
          Right (AllowNewer name (if version == nullVersion then Nothing else Just version) dependency)
    _ ->
      Left
        ( "unsupported allow-newer entry `"
            ++ value
            ++ "`; name one package and one dependency, as in `records-sop:deepseq`"
        )

renderAllowNewer :: AllowNewer -> String
renderAllowNewer (AllowNewer name version dependency) =
  prettyShow name ++ maybe "" (("-" ++) . prettyShow) version ++ ":" ++ prettyShow dependency

allowNewerMatches :: PackageName -> Version -> AllowNewer -> Bool
allowNewerMatches name version entry =
  allowNewerPackage entry == name && maybe True (== version) (allowNewerVersion entry)

-- | A dependency whose locked version its package's own bounds reject.
data RelaxedBound = RelaxedBound
  { relaxedDependency :: PackageName
  , relaxedVersion :: Version
  , -- | Every upper-bounded range on the dependency, beside its relaxed form.
    relaxedRanges :: [(VersionRange, VersionRange)]
  }
  deriving (Eq, Show)

-- | The upper-bounded ranges a package puts on a dependency, in every component
-- and conditional branch, paired with the same ranges without the bound.
upperBoundsOn :: PackageName -> GenericPackageDescription -> [(VersionRange, VersionRange)]
upperBoundsOn dependency description =
  sortOn
    (prettyShow . fst)
    ( nub
        [ (range, removeUpperBound range)
        | Dependency name range _libraries <- declared
        , name == dependency
        , removeUpperBound range /= range
        ]
    )
  where
    declared =
      toListOf (L.traverseBuildInfos . L.targetBuildDepends . traverse) description
        ++ toListOf (L.packageDescription . L.setupBuildInfo . traverse . L.setupDepends . traverse) description

-- | Drop the upper bounds on the named dependencies only. The ranges found must
-- be exactly the expected ones, so an unreviewed revision is never relaxed.
relaxBounds :: [(PackageName, [VersionRange])] -> GenericPackageDescription -> Either String GenericPackageDescription
relaxBounds expected description = do
  mapM_ check expected
  pure (transformAllBuildDepends relax description)
  where
    check (dependency, ranges) = do
      let found = map (prettyShow . fst) (upperBoundsOn dependency description)
          wanted = nub (sortOn id (map prettyShow ranges))
      unless (not (null wanted) && found == wanted) . Left $
        "bounds on `"
          ++ prettyShow dependency
          ++ "` differ from the lock: expected "
          ++ list wanted
          ++ ", found "
          ++ list found
    list [] = "no upper bound"
    list values = intercalate " and " ["`" ++ value ++ "`" | value <- values]
    relax dependency@(Dependency name range libraries)
      | name `elem` map fst expected = Dependency name (removeUpperBound range) libraries
      | otherwise = dependency
