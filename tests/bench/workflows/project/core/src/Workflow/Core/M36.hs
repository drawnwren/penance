{-# LANGUAGE DeriveGeneric #-}
{-# LANGUAGE OverloadedStrings #-}

module Workflow.Core.M36 where

import Data.Aeson (FromJSON, ToJSON)
import qualified Data.Map.Strict as Map
import Data.Text (Text)
import qualified Data.Text as Text
import GHC.Generics (Generic)
import qualified Workflow.Core.M08
import qualified Workflow.Core.M01

data RecCore36 = RecCore36
  { _recCore36Id :: Int
  , _recCore36Name :: Text
  , _recCore36Tags :: [Text]
  , _recCore36Totals :: Map.Map Text Int
  , _recCore36Parent :: Maybe Int
  }
  deriving (Eq, Show, Generic)

instance FromJSON RecCore36

instance ToJSON RecCore36

data RecCore36Event
  = RecCore36Created RecCore36
  | RecCore36Renamed Int Text
  | RecCore36Tagged Int [Text]
  | RecCore36Removed Int
  deriving (Eq, Show, Generic)

instance FromJSON RecCore36Event

instance ToJSON RecCore36Event

defaultRecCore36 :: RecCore36
defaultRecCore36 =
  RecCore36
    { _recCore36Id = 36
    , _recCore36Name = "bench-salt-0"
    , _recCore36Tags = [Workflow.Core.M08.summaryCore08, Workflow.Core.M01.summaryCore01]
    , _recCore36Totals = Map.fromList [("weight", weightCore36)]
    , _recCore36Parent = Nothing
    }

applyRecCore36 :: RecCore36Event -> RecCore36 -> RecCore36
applyRecCore36 event value = case event of
  RecCore36Created new -> new
  RecCore36Renamed key name | key == _recCore36Id value -> value {_recCore36Name = Text.strip name}
  RecCore36Tagged key tags | key == _recCore36Id value -> value {_recCore36Tags = tags <> _recCore36Tags value}
  RecCore36Removed key | key == _recCore36Id value -> value {_recCore36Parent = Nothing}
  _ -> value

weightCore36 :: Int
weightCore36 = 36 + Workflow.Core.M08.weightCore08 + Workflow.Core.M01.weightCore01

summaryCore36 :: Text
summaryCore36 = Text.intercalate ":" [_recCore36Name defaultRecCore36, Text.pack (show weightCore36)]
