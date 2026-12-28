{-# LANGUAGE DeriveGeneric #-}
{-# LANGUAGE OverloadedStrings #-}

module Workflow.Core.M01 where

import Data.Aeson (FromJSON, ToJSON)
import qualified Data.Map.Strict as Map
import Data.Text (Text)
import qualified Data.Text as Text
import GHC.Generics (Generic)

data RecCore01 = RecCore01
  { _recCore01Id :: Int
  , _recCore01Name :: Text
  , _recCore01Tags :: [Text]
  , _recCore01Totals :: Map.Map Text Int
  , _recCore01Parent :: Maybe Int
  }
  deriving (Eq, Show, Generic)

instance FromJSON RecCore01

instance ToJSON RecCore01

data RecCore01Event
  = RecCore01Created RecCore01
  | RecCore01Renamed Int Text
  | RecCore01Tagged Int [Text]
  | RecCore01Removed Int
  deriving (Eq, Show, Generic)

instance FromJSON RecCore01Event

instance ToJSON RecCore01Event

defaultRecCore01 :: RecCore01
defaultRecCore01 =
  RecCore01
    { _recCore01Id = 1
    , _recCore01Name = "bench-salt-0"
    , _recCore01Tags = []
    , _recCore01Totals = Map.fromList [("weight", weightCore01)]
    , _recCore01Parent = Nothing
    }

applyRecCore01 :: RecCore01Event -> RecCore01 -> RecCore01
applyRecCore01 event value = case event of
  RecCore01Created new -> new
  RecCore01Renamed key name | key == _recCore01Id value -> value {_recCore01Name = Text.strip name}
  RecCore01Tagged key tags | key == _recCore01Id value -> value {_recCore01Tags = tags <> _recCore01Tags value}
  RecCore01Removed key | key == _recCore01Id value -> value {_recCore01Parent = Nothing}
  _ -> value

weightCore01 :: Int
weightCore01 = 1

summaryCore01 :: Text
summaryCore01 = Text.intercalate ":" [_recCore01Name defaultRecCore01, Text.pack (show weightCore01)]
