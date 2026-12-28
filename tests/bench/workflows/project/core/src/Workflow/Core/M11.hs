{-# LANGUAGE DeriveGeneric #-}
{-# LANGUAGE OverloadedStrings #-}

module Workflow.Core.M11 where

import Data.Aeson (FromJSON, ToJSON)
import qualified Data.Map.Strict as Map
import Data.Text (Text)
import qualified Data.Text as Text
import GHC.Generics (Generic)
import qualified Workflow.Core.M03
import qualified Workflow.Core.M01

data RecCore11 = RecCore11
  { _recCore11Id :: Int
  , _recCore11Name :: Text
  , _recCore11Tags :: [Text]
  , _recCore11Totals :: Map.Map Text Int
  , _recCore11Parent :: Maybe Int
  }
  deriving (Eq, Show, Generic)

instance FromJSON RecCore11

instance ToJSON RecCore11

data RecCore11Event
  = RecCore11Created RecCore11
  | RecCore11Renamed Int Text
  | RecCore11Tagged Int [Text]
  | RecCore11Removed Int
  deriving (Eq, Show, Generic)

instance FromJSON RecCore11Event

instance ToJSON RecCore11Event

defaultRecCore11 :: RecCore11
defaultRecCore11 =
  RecCore11
    { _recCore11Id = 11
    , _recCore11Name = "bench-salt-0"
    , _recCore11Tags = [Workflow.Core.M03.summaryCore03, Workflow.Core.M01.summaryCore01]
    , _recCore11Totals = Map.fromList [("weight", weightCore11)]
    , _recCore11Parent = Nothing
    }

applyRecCore11 :: RecCore11Event -> RecCore11 -> RecCore11
applyRecCore11 event value = case event of
  RecCore11Created new -> new
  RecCore11Renamed key name | key == _recCore11Id value -> value {_recCore11Name = Text.strip name}
  RecCore11Tagged key tags | key == _recCore11Id value -> value {_recCore11Tags = tags <> _recCore11Tags value}
  RecCore11Removed key | key == _recCore11Id value -> value {_recCore11Parent = Nothing}
  _ -> value

weightCore11 :: Int
weightCore11 = 11 + Workflow.Core.M03.weightCore03 + Workflow.Core.M01.weightCore01

summaryCore11 :: Text
summaryCore11 = Text.intercalate ":" [_recCore11Name defaultRecCore11, Text.pack (show weightCore11)]
