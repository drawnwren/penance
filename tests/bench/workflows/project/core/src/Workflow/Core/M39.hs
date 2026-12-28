{-# LANGUAGE DeriveGeneric #-}
{-# LANGUAGE OverloadedStrings #-}

module Workflow.Core.M39 where

import Data.Aeson (FromJSON, ToJSON)
import qualified Data.Map.Strict as Map
import Data.Text (Text)
import qualified Data.Text as Text
import GHC.Generics (Generic)
import qualified Workflow.Core.M38

data RecCore39 = RecCore39
  { _recCore39Id :: Int
  , _recCore39Name :: Text
  , _recCore39Tags :: [Text]
  , _recCore39Totals :: Map.Map Text Int
  , _recCore39Parent :: Maybe Int
  }
  deriving (Eq, Show, Generic)

instance FromJSON RecCore39

instance ToJSON RecCore39

data RecCore39Event
  = RecCore39Created RecCore39
  | RecCore39Renamed Int Text
  | RecCore39Tagged Int [Text]
  | RecCore39Removed Int
  deriving (Eq, Show, Generic)

instance FromJSON RecCore39Event

instance ToJSON RecCore39Event

defaultRecCore39 :: RecCore39
defaultRecCore39 =
  RecCore39
    { _recCore39Id = 39
    , _recCore39Name = "bench-salt-0"
    , _recCore39Tags = [Workflow.Core.M38.summaryCore38]
    , _recCore39Totals = Map.fromList [("weight", weightCore39)]
    , _recCore39Parent = Nothing
    }

applyRecCore39 :: RecCore39Event -> RecCore39 -> RecCore39
applyRecCore39 event value = case event of
  RecCore39Created new -> new
  RecCore39Renamed key name | key == _recCore39Id value -> value {_recCore39Name = Text.strip name}
  RecCore39Tagged key tags | key == _recCore39Id value -> value {_recCore39Tags = tags <> _recCore39Tags value}
  RecCore39Removed key | key == _recCore39Id value -> value {_recCore39Parent = Nothing}
  _ -> value

weightCore39 :: Int
weightCore39 = 39 + Workflow.Core.M38.weightCore38

summaryCore39 :: Text
summaryCore39 = Text.intercalate ":" [_recCore39Name defaultRecCore39, Text.pack (show weightCore39)]
