{-# LANGUAGE DeriveGeneric #-}
{-# LANGUAGE OverloadedStrings #-}

module Workflow.Core.M21 where

import Data.Aeson (FromJSON, ToJSON)
import qualified Data.Map.Strict as Map
import Data.Text (Text)
import qualified Data.Text as Text
import GHC.Generics (Generic)
import qualified Workflow.Core.M05
import qualified Workflow.Core.M01

data RecCore21 = RecCore21
  { _recCore21Id :: Int
  , _recCore21Name :: Text
  , _recCore21Tags :: [Text]
  , _recCore21Totals :: Map.Map Text Int
  , _recCore21Parent :: Maybe Int
  }
  deriving (Eq, Show, Generic)

instance FromJSON RecCore21

instance ToJSON RecCore21

data RecCore21Event
  = RecCore21Created RecCore21
  | RecCore21Renamed Int Text
  | RecCore21Tagged Int [Text]
  | RecCore21Removed Int
  deriving (Eq, Show, Generic)

instance FromJSON RecCore21Event

instance ToJSON RecCore21Event

defaultRecCore21 :: RecCore21
defaultRecCore21 =
  RecCore21
    { _recCore21Id = 21
    , _recCore21Name = "bench-salt-0"
    , _recCore21Tags = [Workflow.Core.M05.summaryCore05, Workflow.Core.M01.summaryCore01]
    , _recCore21Totals = Map.fromList [("weight", weightCore21)]
    , _recCore21Parent = Nothing
    }

applyRecCore21 :: RecCore21Event -> RecCore21 -> RecCore21
applyRecCore21 event value = case event of
  RecCore21Created new -> new
  RecCore21Renamed key name | key == _recCore21Id value -> value {_recCore21Name = Text.strip name}
  RecCore21Tagged key tags | key == _recCore21Id value -> value {_recCore21Tags = tags <> _recCore21Tags value}
  RecCore21Removed key | key == _recCore21Id value -> value {_recCore21Parent = Nothing}
  _ -> value

weightCore21 :: Int
weightCore21 = 21 + Workflow.Core.M05.weightCore05 + Workflow.Core.M01.weightCore01

summaryCore21 :: Text
summaryCore21 = Text.intercalate ":" [_recCore21Name defaultRecCore21, Text.pack (show weightCore21)]
