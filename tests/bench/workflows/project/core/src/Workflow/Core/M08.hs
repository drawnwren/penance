{-# LANGUAGE DeriveGeneric #-}
{-# LANGUAGE OverloadedStrings #-}

module Workflow.Core.M08 where

import Data.Aeson (FromJSON, ToJSON)
import qualified Data.Map.Strict as Map
import Data.Text (Text)
import qualified Data.Text as Text
import GHC.Generics (Generic)
import qualified Workflow.Core.M07

data RecCore08 = RecCore08
  { _recCore08Id :: Int
  , _recCore08Name :: Text
  , _recCore08Tags :: [Text]
  , _recCore08Totals :: Map.Map Text Int
  , _recCore08Parent :: Maybe Int
  }
  deriving (Eq, Show, Generic)

instance FromJSON RecCore08

instance ToJSON RecCore08

data RecCore08Event
  = RecCore08Created RecCore08
  | RecCore08Renamed Int Text
  | RecCore08Tagged Int [Text]
  | RecCore08Removed Int
  deriving (Eq, Show, Generic)

instance FromJSON RecCore08Event

instance ToJSON RecCore08Event

defaultRecCore08 :: RecCore08
defaultRecCore08 =
  RecCore08
    { _recCore08Id = 8
    , _recCore08Name = "bench-salt-0"
    , _recCore08Tags = [Workflow.Core.M07.summaryCore07]
    , _recCore08Totals = Map.fromList [("weight", weightCore08)]
    , _recCore08Parent = Nothing
    }

applyRecCore08 :: RecCore08Event -> RecCore08 -> RecCore08
applyRecCore08 event value = case event of
  RecCore08Created new -> new
  RecCore08Renamed key name | key == _recCore08Id value -> value {_recCore08Name = Text.strip name}
  RecCore08Tagged key tags | key == _recCore08Id value -> value {_recCore08Tags = tags <> _recCore08Tags value}
  RecCore08Removed key | key == _recCore08Id value -> value {_recCore08Parent = Nothing}
  _ -> value

weightCore08 :: Int
weightCore08 = 8 + Workflow.Core.M07.weightCore07

summaryCore08 :: Text
summaryCore08 = Text.intercalate ":" [_recCore08Name defaultRecCore08, Text.pack (show weightCore08)]
