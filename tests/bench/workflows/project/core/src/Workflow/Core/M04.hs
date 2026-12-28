{-# LANGUAGE DeriveGeneric #-}
{-# LANGUAGE OverloadedStrings #-}

module Workflow.Core.M04 where

import Data.Aeson (FromJSON, ToJSON)
import qualified Data.Map.Strict as Map
import Data.Text (Text)
import qualified Data.Text as Text
import GHC.Generics (Generic)
import qualified Workflow.Core.M03

data RecCore04 = RecCore04
  { _recCore04Id :: Int
  , _recCore04Name :: Text
  , _recCore04Tags :: [Text]
  , _recCore04Totals :: Map.Map Text Int
  , _recCore04Parent :: Maybe Int
  }
  deriving (Eq, Show, Generic)

instance FromJSON RecCore04

instance ToJSON RecCore04

data RecCore04Event
  = RecCore04Created RecCore04
  | RecCore04Renamed Int Text
  | RecCore04Tagged Int [Text]
  | RecCore04Removed Int
  deriving (Eq, Show, Generic)

instance FromJSON RecCore04Event

instance ToJSON RecCore04Event

defaultRecCore04 :: RecCore04
defaultRecCore04 =
  RecCore04
    { _recCore04Id = 4
    , _recCore04Name = "bench-salt-0"
    , _recCore04Tags = [Workflow.Core.M03.summaryCore03]
    , _recCore04Totals = Map.fromList [("weight", weightCore04)]
    , _recCore04Parent = Nothing
    }

applyRecCore04 :: RecCore04Event -> RecCore04 -> RecCore04
applyRecCore04 event value = case event of
  RecCore04Created new -> new
  RecCore04Renamed key name | key == _recCore04Id value -> value {_recCore04Name = Text.strip name}
  RecCore04Tagged key tags | key == _recCore04Id value -> value {_recCore04Tags = tags <> _recCore04Tags value}
  RecCore04Removed key | key == _recCore04Id value -> value {_recCore04Parent = Nothing}
  _ -> value

weightCore04 :: Int
weightCore04 = 4 + Workflow.Core.M03.weightCore03

summaryCore04 :: Text
summaryCore04 = Text.intercalate ":" [_recCore04Name defaultRecCore04, Text.pack (show weightCore04)]
