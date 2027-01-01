-- | What the Cabal solver decided. Pure, so both `repent` and the Wasm planner
-- can use it.
module Penance.ResolvedPlan
  ( ResolvedPlan (..)
  , LocalComponentUnit (..)
  , localUnit
  , ExternalSource (..)
  , ExternalUnit (..)
  , HackageUrl (..)
  , SdistHash (..)
  , UnitId
  , mkUnitId
  , renderUnitId
  , FlagAssignment
  , flagAssignment
  , renderFlagAssignment
  ) where

import Control.Monad (unless)
import Data.List (sortOn)
import qualified Data.Map.Strict as Map
import qualified Data.Set as Set
import Distribution.Pretty (prettyShow)
import Distribution.System (Platform)
import Distribution.Types.PackageName (PackageName)
import Distribution.Version (Version)
import Penance.BoundRelaxation (RelaxedBound)

data ExternalUnit = ExternalUnit
  { externalUnitId :: UnitId
  , externalUnitName :: PackageName
  , externalUnitVersion :: Version
  , externalUnitFlags :: FlagAssignment
  , externalUnitComponent :: Maybe String
  , externalUnitStyle :: String
  , externalUnitSource :: ExternalSource
  , externalUnitDepends :: [UnitId]
  , externalUnitExeDepends :: [UnitId]
  , externalUnitInstantiatedWith :: [(String, UnitId)]
  , -- | Hash of the .cabal revision the solver read.
    externalUnitCabalSha256 :: Maybe String
  , -- | Whether that file came from the project's patches, not from Hackage.
    externalUnitPatched :: Bool
  , externalUnitRelaxedBounds :: [RelaxedBound]
  }
  deriving (Eq, Show)

data LocalComponentUnit = LocalComponentUnit
  { localUnitId :: UnitId
  , localUnitPackageName :: PackageName
  , localUnitComponent :: String
  , localUnitExternalDepends :: [UnitId]
  , localUnitExternalExeDepends :: [UnitId]
  }
  deriving (Eq, Show)

data ResolvedPlan = ResolvedPlan
  { resolvedExternalUnits :: [ExternalUnit]
  , resolvedLocalComponents :: [LocalComponentUnit]
  , -- | Backpack instantiations of local libraries, which plan.json lists beside
    -- the indefinite unit under the same component name.
    resolvedInstantiations :: [UnitId]
  , resolvedPlatform :: Platform
  , resolvedLocalFlags :: Map.Map PackageName FlagAssignment
  }
  deriving (Eq, Show)

-- | The unit of one component of a local package.
localUnit :: ResolvedPlan -> PackageName -> String -> Either String LocalComponentUnit
localUnit plan owner component =
  case [unit | unit <- resolvedLocalComponents plan, localUnitPackageName unit == owner, localUnitComponent unit == component] of
    [unit] -> Right unit
    found -> Left ((if null found then "no" else "more than one") ++ " solved unit for `" ++ prettyShow owner ++ ":" ++ component ++ "`; run `repent`")

data ExternalSource
  = GhcBoot
  | HackageSdist
      { hackageSdistUrl :: HackageUrl
      , hackageSdistSha256 :: SdistHash
      }
  deriving (Eq, Show)

newtype HackageUrl = HackageUrl {renderHackageUrl :: String}
  deriving (Eq, Ord, Show)

newtype SdistHash = SdistHash {renderSdistHash :: String}
  deriving (Eq, Ord, Show)

newtype UnitId = UnitId String
  deriving (Eq, Ord, Show)

mkUnitId :: String -> Either String UnitId
mkUnitId value
  | null value = Left "a unit id must not be empty"
  | otherwise = Right (UnitId value)

renderUnitId :: UnitId -> String
renderUnitId (UnitId value) = value

newtype FlagAssignment = FlagAssignment [(String, Bool)]
  deriving (Eq, Ord, Show)

flagAssignment :: [(String, Bool)] -> Either String FlagAssignment
flagAssignment entries = do
  let ordered = sortOn fst entries
      names = map fst ordered
  unless (all (not . null) names) $ Left "flag names must not be empty"
  unless (length names == Set.size (Set.fromList names)) $ Left "a flag assignment contains duplicate names"
  pure (FlagAssignment ordered)

renderFlagAssignment :: FlagAssignment -> [(String, Bool)]
renderFlagAssignment (FlagAssignment entries) = entries

