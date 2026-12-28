{-# LANGUAGE DeriveGeneric #-}
{-# LANGUAGE OverloadedStrings #-}

module Workflow.Core.M17 where

import Data.Aeson (FromJSON, ToJSON)
import qualified Data.Map.Strict as Map
import Data.Text (Text)
import qualified Data.Text as Text
import GHC.Generics (Generic)
import qualified Workflow.Core.M16

data RecCore17 = RecCore17
  { _recCore17Id :: Int
  , _recCore17Name :: Text
  , _recCore17Tags :: [Text]
  , _recCore17Totals :: Map.Map Text Int
  , _recCore17Parent :: Maybe Int
  }
  deriving (Eq, Show, Generic)

instance FromJSON RecCore17

instance ToJSON RecCore17

data RecCore17Event
  = RecCore17Created RecCore17
  | RecCore17Renamed Int Text
  | RecCore17Tagged Int [Text]
  | RecCore17Removed Int
  deriving (Eq, Show, Generic)

instance FromJSON RecCore17Event

instance ToJSON RecCore17Event

defaultRecCore17 :: RecCore17
defaultRecCore17 =
  RecCore17
    { _recCore17Id = 17
    , _recCore17Name = "bench-salt-0"
    , _recCore17Tags = [Workflow.Core.M16.summaryCore16]
    , _recCore17Totals = Map.fromList [("weight", weightCore17)]
    , _recCore17Parent = Nothing
    }

applyRecCore17 :: RecCore17Event -> RecCore17 -> RecCore17
applyRecCore17 event value = case event of
  RecCore17Created new -> new
  RecCore17Renamed key name | key == _recCore17Id value -> value {_recCore17Name = Text.strip name}
  RecCore17Tagged key tags | key == _recCore17Id value -> value {_recCore17Tags = tags <> _recCore17Tags value}
  RecCore17Removed key | key == _recCore17Id value -> value {_recCore17Parent = Nothing}
  _ -> value

weightCore17 :: Int
weightCore17 = 17 + Workflow.Core.M16.weightCore16

summaryCore17 :: Text
summaryCore17 = Text.intercalate ":" [_recCore17Name defaultRecCore17, Text.pack (show weightCore17)]
