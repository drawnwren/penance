{-# LANGUAGE DeriveGeneric #-}
{-# LANGUAGE OverloadedStrings #-}

module Workflow.Server.M17 where

import Data.Aeson (FromJSON, ToJSON)
import qualified Data.Map.Strict as Map
import Data.Text (Text)
import qualified Data.Text as Text
import GHC.Generics (Generic)
import qualified Workflow.Server.M16
import qualified Workflow.Api.M02

data RecServer17 = RecServer17
  { _recServer17Id :: Int
  , _recServer17Name :: Text
  , _recServer17Tags :: [Text]
  , _recServer17Totals :: Map.Map Text Int
  , _recServer17Parent :: Maybe Int
  }
  deriving (Eq, Show, Generic)

instance FromJSON RecServer17

instance ToJSON RecServer17

data RecServer17Event
  = RecServer17Created RecServer17
  | RecServer17Renamed Int Text
  | RecServer17Tagged Int [Text]
  | RecServer17Removed Int
  deriving (Eq, Show, Generic)

instance FromJSON RecServer17Event

instance ToJSON RecServer17Event

defaultRecServer17 :: RecServer17
defaultRecServer17 =
  RecServer17
    { _recServer17Id = 17
    , _recServer17Name = "bench-salt-0"
    , _recServer17Tags = [Workflow.Server.M16.summaryServer16, Workflow.Api.M02.summaryApi02]
    , _recServer17Totals = Map.fromList [("weight", weightServer17)]
    , _recServer17Parent = Nothing
    }

applyRecServer17 :: RecServer17Event -> RecServer17 -> RecServer17
applyRecServer17 event value = case event of
  RecServer17Created new -> new
  RecServer17Renamed key name | key == _recServer17Id value -> value {_recServer17Name = Text.strip name}
  RecServer17Tagged key tags | key == _recServer17Id value -> value {_recServer17Tags = tags <> _recServer17Tags value}
  RecServer17Removed key | key == _recServer17Id value -> value {_recServer17Parent = Nothing}
  _ -> value

weightServer17 :: Int
weightServer17 = 17 + Workflow.Server.M16.weightServer16 + Workflow.Api.M02.weightApi02

summaryServer17 :: Text
summaryServer17 = Text.intercalate ":" [_recServer17Name defaultRecServer17, Text.pack (show weightServer17)]
