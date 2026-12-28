{-# LANGUAGE DeriveGeneric #-}
{-# LANGUAGE OverloadedStrings #-}

module Workflow.Core.M37 where

import Data.Aeson (FromJSON, ToJSON)
import qualified Data.Map.Strict as Map
import Data.Text (Text)
import qualified Data.Text as Text
import GHC.Generics (Generic)
import qualified Workflow.Core.M36

data RecCore37 = RecCore37
  { _recCore37Id :: Int
  , _recCore37Name :: Text
  , _recCore37Tags :: [Text]
  , _recCore37Totals :: Map.Map Text Int
  , _recCore37Parent :: Maybe Int
  }
  deriving (Eq, Show, Generic)

instance FromJSON RecCore37

instance ToJSON RecCore37

data RecCore37Event
  = RecCore37Created RecCore37
  | RecCore37Renamed Int Text
  | RecCore37Tagged Int [Text]
  | RecCore37Removed Int
  deriving (Eq, Show, Generic)

instance FromJSON RecCore37Event

instance ToJSON RecCore37Event

defaultRecCore37 :: RecCore37
defaultRecCore37 =
  RecCore37
    { _recCore37Id = 37
    , _recCore37Name = "bench-salt-0"
    , _recCore37Tags = [Workflow.Core.M36.summaryCore36]
    , _recCore37Totals = Map.fromList [("weight", weightCore37)]
    , _recCore37Parent = Nothing
    }

applyRecCore37 :: RecCore37Event -> RecCore37 -> RecCore37
applyRecCore37 event value = case event of
  RecCore37Created new -> new
  RecCore37Renamed key name | key == _recCore37Id value -> value {_recCore37Name = Text.strip name}
  RecCore37Tagged key tags | key == _recCore37Id value -> value {_recCore37Tags = tags <> _recCore37Tags value}
  RecCore37Removed key | key == _recCore37Id value -> value {_recCore37Parent = Nothing}
  _ -> value

weightCore37 :: Int
weightCore37 = 37 + Workflow.Core.M36.weightCore36

summaryCore37 :: Text
summaryCore37 = Text.intercalate ":" [_recCore37Name defaultRecCore37, Text.pack (show weightCore37)]
