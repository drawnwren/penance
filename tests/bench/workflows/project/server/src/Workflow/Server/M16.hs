{-# LANGUAGE DeriveGeneric #-}
{-# LANGUAGE OverloadedStrings #-}

module Workflow.Server.M16 where

import Data.Aeson (FromJSON, ToJSON)
import qualified Data.Map.Strict as Map
import Data.Text (Text)
import qualified Data.Text as Text
import GHC.Generics (Generic)
import qualified Workflow.Server.M04
import qualified Workflow.Server.M01
import qualified Workflow.Api.M24

data RecServer16 = RecServer16
  { _recServer16Id :: Int
  , _recServer16Name :: Text
  , _recServer16Tags :: [Text]
  , _recServer16Totals :: Map.Map Text Int
  , _recServer16Parent :: Maybe Int
  }
  deriving (Eq, Show, Generic)

instance FromJSON RecServer16

instance ToJSON RecServer16

data RecServer16Event
  = RecServer16Created RecServer16
  | RecServer16Renamed Int Text
  | RecServer16Tagged Int [Text]
  | RecServer16Removed Int
  deriving (Eq, Show, Generic)

instance FromJSON RecServer16Event

instance ToJSON RecServer16Event

defaultRecServer16 :: RecServer16
defaultRecServer16 =
  RecServer16
    { _recServer16Id = 16
    , _recServer16Name = "bench-salt-0"
    , _recServer16Tags = [Workflow.Server.M04.summaryServer04, Workflow.Server.M01.summaryServer01, Workflow.Api.M24.summaryApi24]
    , _recServer16Totals = Map.fromList [("weight", weightServer16)]
    , _recServer16Parent = Nothing
    }

applyRecServer16 :: RecServer16Event -> RecServer16 -> RecServer16
applyRecServer16 event value = case event of
  RecServer16Created new -> new
  RecServer16Renamed key name | key == _recServer16Id value -> value {_recServer16Name = Text.strip name}
  RecServer16Tagged key tags | key == _recServer16Id value -> value {_recServer16Tags = tags <> _recServer16Tags value}
  RecServer16Removed key | key == _recServer16Id value -> value {_recServer16Parent = Nothing}
  _ -> value

weightServer16 :: Int
weightServer16 = 16 + Workflow.Server.M04.weightServer04 + Workflow.Server.M01.weightServer01 + Workflow.Api.M24.weightApi24

summaryServer16 :: Text
summaryServer16 = Text.intercalate ":" [_recServer16Name defaultRecServer16, Text.pack (show weightServer16)]
