{-# LANGUAGE DeriveGeneric #-}
{-# LANGUAGE OverloadedStrings #-}

module Workflow.Core.M16 where

import Data.Aeson (FromJSON, ToJSON)
import qualified Data.Map.Strict as Map
import Data.Text (Text)
import qualified Data.Text as Text
import GHC.Generics (Generic)
import qualified Workflow.Core.M04
import qualified Workflow.Core.M01

data RecCore16 = RecCore16
  { _recCore16Id :: Int
  , _recCore16Name :: Text
  , _recCore16Tags :: [Text]
  , _recCore16Totals :: Map.Map Text Int
  , _recCore16Parent :: Maybe Int
  }
  deriving (Eq, Show, Generic)

instance FromJSON RecCore16

instance ToJSON RecCore16

data RecCore16Event
  = RecCore16Created RecCore16
  | RecCore16Renamed Int Text
  | RecCore16Tagged Int [Text]
  | RecCore16Removed Int
  deriving (Eq, Show, Generic)

instance FromJSON RecCore16Event

instance ToJSON RecCore16Event

defaultRecCore16 :: RecCore16
defaultRecCore16 =
  RecCore16
    { _recCore16Id = 16
    , _recCore16Name = "bench-salt-0"
    , _recCore16Tags = [Workflow.Core.M04.summaryCore04, Workflow.Core.M01.summaryCore01]
    , _recCore16Totals = Map.fromList [("weight", weightCore16)]
    , _recCore16Parent = Nothing
    }

applyRecCore16 :: RecCore16Event -> RecCore16 -> RecCore16
applyRecCore16 event value = case event of
  RecCore16Created new -> new
  RecCore16Renamed key name | key == _recCore16Id value -> value {_recCore16Name = Text.strip name}
  RecCore16Tagged key tags | key == _recCore16Id value -> value {_recCore16Tags = tags <> _recCore16Tags value}
  RecCore16Removed key | key == _recCore16Id value -> value {_recCore16Parent = Nothing}
  _ -> value

weightCore16 :: Int
weightCore16 = 16 + Workflow.Core.M04.weightCore04 + Workflow.Core.M01.weightCore01

summaryCore16 :: Text
summaryCore16 = Text.intercalate ":" [_recCore16Name defaultRecCore16, Text.pack (show weightCore16)]
