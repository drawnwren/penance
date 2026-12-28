{-# LANGUAGE DeriveGeneric #-}
{-# LANGUAGE OverloadedStrings #-}

module Workflow.Core.M27 where

import Data.Aeson (FromJSON, ToJSON)
import qualified Data.Map.Strict as Map
import Data.Text (Text)
import qualified Data.Text as Text
import GHC.Generics (Generic)
import qualified Workflow.Core.M26

data RecCore27 = RecCore27
  { _recCore27Id :: Int
  , _recCore27Name :: Text
  , _recCore27Tags :: [Text]
  , _recCore27Totals :: Map.Map Text Int
  , _recCore27Parent :: Maybe Int
  }
  deriving (Eq, Show, Generic)

instance FromJSON RecCore27

instance ToJSON RecCore27

data RecCore27Event
  = RecCore27Created RecCore27
  | RecCore27Renamed Int Text
  | RecCore27Tagged Int [Text]
  | RecCore27Removed Int
  deriving (Eq, Show, Generic)

instance FromJSON RecCore27Event

instance ToJSON RecCore27Event

defaultRecCore27 :: RecCore27
defaultRecCore27 =
  RecCore27
    { _recCore27Id = 27
    , _recCore27Name = "bench-salt-0"
    , _recCore27Tags = [Workflow.Core.M26.summaryCore26]
    , _recCore27Totals = Map.fromList [("weight", weightCore27)]
    , _recCore27Parent = Nothing
    }

applyRecCore27 :: RecCore27Event -> RecCore27 -> RecCore27
applyRecCore27 event value = case event of
  RecCore27Created new -> new
  RecCore27Renamed key name | key == _recCore27Id value -> value {_recCore27Name = Text.strip name}
  RecCore27Tagged key tags | key == _recCore27Id value -> value {_recCore27Tags = tags <> _recCore27Tags value}
  RecCore27Removed key | key == _recCore27Id value -> value {_recCore27Parent = Nothing}
  _ -> value

weightCore27 :: Int
weightCore27 = 27 + Workflow.Core.M26.weightCore26

summaryCore27 :: Text
summaryCore27 = Text.intercalate ":" [_recCore27Name defaultRecCore27, Text.pack (show weightCore27)]
