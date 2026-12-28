{-# LANGUAGE DeriveGeneric #-}
{-# LANGUAGE OverloadedStrings #-}

module Workflow.Server.M11 where

import Data.Aeson (FromJSON, ToJSON)
import qualified Data.Map.Strict as Map
import Data.Text (Text)
import qualified Data.Text as Text
import GHC.Generics (Generic)
import qualified Workflow.Server.M03
import qualified Workflow.Server.M01
import qualified Workflow.Api.M09

data RecServer11 = RecServer11
  { _recServer11Id :: Int
  , _recServer11Name :: Text
  , _recServer11Tags :: [Text]
  , _recServer11Totals :: Map.Map Text Int
  , _recServer11Parent :: Maybe Int
  }
  deriving (Eq, Show, Generic)

instance FromJSON RecServer11

instance ToJSON RecServer11

data RecServer11Event
  = RecServer11Created RecServer11
  | RecServer11Renamed Int Text
  | RecServer11Tagged Int [Text]
  | RecServer11Removed Int
  deriving (Eq, Show, Generic)

instance FromJSON RecServer11Event

instance ToJSON RecServer11Event

defaultRecServer11 :: RecServer11
defaultRecServer11 =
  RecServer11
    { _recServer11Id = 11
    , _recServer11Name = "bench-salt-0"
    , _recServer11Tags = [Workflow.Server.M03.summaryServer03, Workflow.Server.M01.summaryServer01, Workflow.Api.M09.summaryApi09]
    , _recServer11Totals = Map.fromList [("weight", weightServer11)]
    , _recServer11Parent = Nothing
    }

applyRecServer11 :: RecServer11Event -> RecServer11 -> RecServer11
applyRecServer11 event value = case event of
  RecServer11Created new -> new
  RecServer11Renamed key name | key == _recServer11Id value -> value {_recServer11Name = Text.strip name}
  RecServer11Tagged key tags | key == _recServer11Id value -> value {_recServer11Tags = tags <> _recServer11Tags value}
  RecServer11Removed key | key == _recServer11Id value -> value {_recServer11Parent = Nothing}
  _ -> value

weightServer11 :: Int
weightServer11 = 11 + Workflow.Server.M03.weightServer03 + Workflow.Server.M01.weightServer01 + Workflow.Api.M09.weightApi09

summaryServer11 :: Text
summaryServer11 = Text.intercalate ":" [_recServer11Name defaultRecServer11, Text.pack (show weightServer11)]
