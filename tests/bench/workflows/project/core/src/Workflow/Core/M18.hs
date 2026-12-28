{-# LANGUAGE DeriveGeneric #-}
{-# LANGUAGE OverloadedStrings #-}

module Workflow.Core.M18 where

import Data.Aeson (FromJSON, ToJSON)
import qualified Data.Map.Strict as Map
import Data.Text (Text)
import qualified Data.Text as Text
import GHC.Generics (Generic)
import qualified Workflow.Core.M17

data RecCore18 = RecCore18
  { _recCore18Id :: Int
  , _recCore18Name :: Text
  , _recCore18Tags :: [Text]
  , _recCore18Totals :: Map.Map Text Int
  , _recCore18Parent :: Maybe Int
  }
  deriving (Eq, Show, Generic)

instance FromJSON RecCore18

instance ToJSON RecCore18

data RecCore18Event
  = RecCore18Created RecCore18
  | RecCore18Renamed Int Text
  | RecCore18Tagged Int [Text]
  | RecCore18Removed Int
  deriving (Eq, Show, Generic)

instance FromJSON RecCore18Event

instance ToJSON RecCore18Event

defaultRecCore18 :: RecCore18
defaultRecCore18 =
  RecCore18
    { _recCore18Id = 18
    , _recCore18Name = "bench-salt-0"
    , _recCore18Tags = [Workflow.Core.M17.summaryCore17]
    , _recCore18Totals = Map.fromList [("weight", weightCore18)]
    , _recCore18Parent = Nothing
    }

applyRecCore18 :: RecCore18Event -> RecCore18 -> RecCore18
applyRecCore18 event value = case event of
  RecCore18Created new -> new
  RecCore18Renamed key name | key == _recCore18Id value -> value {_recCore18Name = Text.strip name}
  RecCore18Tagged key tags | key == _recCore18Id value -> value {_recCore18Tags = tags <> _recCore18Tags value}
  RecCore18Removed key | key == _recCore18Id value -> value {_recCore18Parent = Nothing}
  _ -> value

weightCore18 :: Int
weightCore18 = 18 + Workflow.Core.M17.weightCore17

summaryCore18 :: Text
summaryCore18 = Text.intercalate ":" [_recCore18Name defaultRecCore18, Text.pack (show weightCore18)]
