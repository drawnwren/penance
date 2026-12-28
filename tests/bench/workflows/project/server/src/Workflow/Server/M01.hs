{-# LANGUAGE DeriveGeneric #-}
{-# LANGUAGE OverloadedStrings #-}

module Workflow.Server.M01 where

import Data.Aeson (FromJSON, ToJSON)
import qualified Data.Map.Strict as Map
import Data.Text (Text)
import qualified Data.Text as Text
import GHC.Generics (Generic)
import qualified Workflow.Api.M04

data RecServer01 = RecServer01
  { _recServer01Id :: Int
  , _recServer01Name :: Text
  , _recServer01Tags :: [Text]
  , _recServer01Totals :: Map.Map Text Int
  , _recServer01Parent :: Maybe Int
  }
  deriving (Eq, Show, Generic)

instance FromJSON RecServer01

instance ToJSON RecServer01

data RecServer01Event
  = RecServer01Created RecServer01
  | RecServer01Renamed Int Text
  | RecServer01Tagged Int [Text]
  | RecServer01Removed Int
  deriving (Eq, Show, Generic)

instance FromJSON RecServer01Event

instance ToJSON RecServer01Event

defaultRecServer01 :: RecServer01
defaultRecServer01 =
  RecServer01
    { _recServer01Id = 1
    , _recServer01Name = "bench-salt-0"
    , _recServer01Tags = [Workflow.Api.M04.summaryApi04]
    , _recServer01Totals = Map.fromList [("weight", weightServer01)]
    , _recServer01Parent = Nothing
    }

applyRecServer01 :: RecServer01Event -> RecServer01 -> RecServer01
applyRecServer01 event value = case event of
  RecServer01Created new -> new
  RecServer01Renamed key name | key == _recServer01Id value -> value {_recServer01Name = Text.strip name}
  RecServer01Tagged key tags | key == _recServer01Id value -> value {_recServer01Tags = tags <> _recServer01Tags value}
  RecServer01Removed key | key == _recServer01Id value -> value {_recServer01Parent = Nothing}
  _ -> value

weightServer01 :: Int
weightServer01 = 1 + Workflow.Api.M04.weightApi04

summaryServer01 :: Text
summaryServer01 = Text.intercalate ":" [_recServer01Name defaultRecServer01, Text.pack (show weightServer01)]
