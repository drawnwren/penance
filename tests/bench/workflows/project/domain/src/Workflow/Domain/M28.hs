{-# LANGUAGE DeriveGeneric #-}
{-# LANGUAGE OverloadedStrings #-}

module Workflow.Domain.M28 where

import Data.Aeson (FromJSON, ToJSON)
import qualified Data.Map.Strict as Map
import Data.Text (Text)
import qualified Data.Text as Text
import GHC.Generics (Generic)
import qualified Workflow.Domain.M27
import qualified Workflow.Core.M05

data RecDomain28 = RecDomain28
  { _recDomain28Id :: Int
  , _recDomain28Name :: Text
  , _recDomain28Tags :: [Text]
  , _recDomain28Totals :: Map.Map Text Int
  , _recDomain28Parent :: Maybe Int
  }
  deriving (Eq, Show, Generic)

instance FromJSON RecDomain28

instance ToJSON RecDomain28

data RecDomain28Event
  = RecDomain28Created RecDomain28
  | RecDomain28Renamed Int Text
  | RecDomain28Tagged Int [Text]
  | RecDomain28Removed Int
  deriving (Eq, Show, Generic)

instance FromJSON RecDomain28Event

instance ToJSON RecDomain28Event

defaultRecDomain28 :: RecDomain28
defaultRecDomain28 =
  RecDomain28
    { _recDomain28Id = 28
    , _recDomain28Name = "bench-salt-0"
    , _recDomain28Tags = [Workflow.Domain.M27.summaryDomain27, Workflow.Core.M05.summaryCore05]
    , _recDomain28Totals = Map.fromList [("weight", weightDomain28)]
    , _recDomain28Parent = Nothing
    }

applyRecDomain28 :: RecDomain28Event -> RecDomain28 -> RecDomain28
applyRecDomain28 event value = case event of
  RecDomain28Created new -> new
  RecDomain28Renamed key name | key == _recDomain28Id value -> value {_recDomain28Name = Text.strip name}
  RecDomain28Tagged key tags | key == _recDomain28Id value -> value {_recDomain28Tags = tags <> _recDomain28Tags value}
  RecDomain28Removed key | key == _recDomain28Id value -> value {_recDomain28Parent = Nothing}
  _ -> value

weightDomain28 :: Int
weightDomain28 = 28 + Workflow.Domain.M27.weightDomain27 + Workflow.Core.M05.weightCore05

summaryDomain28 :: Text
summaryDomain28 = Text.intercalate ":" [_recDomain28Name defaultRecDomain28, Text.pack (show weightDomain28)]
