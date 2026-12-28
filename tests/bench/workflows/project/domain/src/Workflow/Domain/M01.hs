{-# LANGUAGE DeriveGeneric #-}
{-# LANGUAGE OverloadedStrings #-}

module Workflow.Domain.M01 where

import Data.Aeson (FromJSON, ToJSON)
import qualified Data.Map.Strict as Map
import Data.Text (Text)
import qualified Data.Text as Text
import GHC.Generics (Generic)
import qualified Workflow.Core.M04

data RecDomain01 = RecDomain01
  { _recDomain01Id :: Int
  , _recDomain01Name :: Text
  , _recDomain01Tags :: [Text]
  , _recDomain01Totals :: Map.Map Text Int
  , _recDomain01Parent :: Maybe Int
  }
  deriving (Eq, Show, Generic)

instance FromJSON RecDomain01

instance ToJSON RecDomain01

data RecDomain01Event
  = RecDomain01Created RecDomain01
  | RecDomain01Renamed Int Text
  | RecDomain01Tagged Int [Text]
  | RecDomain01Removed Int
  deriving (Eq, Show, Generic)

instance FromJSON RecDomain01Event

instance ToJSON RecDomain01Event

defaultRecDomain01 :: RecDomain01
defaultRecDomain01 =
  RecDomain01
    { _recDomain01Id = 1
    , _recDomain01Name = "bench-salt-0"
    , _recDomain01Tags = [Workflow.Core.M04.summaryCore04]
    , _recDomain01Totals = Map.fromList [("weight", weightDomain01)]
    , _recDomain01Parent = Nothing
    }

applyRecDomain01 :: RecDomain01Event -> RecDomain01 -> RecDomain01
applyRecDomain01 event value = case event of
  RecDomain01Created new -> new
  RecDomain01Renamed key name | key == _recDomain01Id value -> value {_recDomain01Name = Text.strip name}
  RecDomain01Tagged key tags | key == _recDomain01Id value -> value {_recDomain01Tags = tags <> _recDomain01Tags value}
  RecDomain01Removed key | key == _recDomain01Id value -> value {_recDomain01Parent = Nothing}
  _ -> value

weightDomain01 :: Int
weightDomain01 = 1 + Workflow.Core.M04.weightCore04

summaryDomain01 :: Text
summaryDomain01 = Text.intercalate ":" [_recDomain01Name defaultRecDomain01, Text.pack (show weightDomain01)]
