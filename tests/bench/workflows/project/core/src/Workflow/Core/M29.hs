{-# LANGUAGE DeriveGeneric #-}
{-# LANGUAGE OverloadedStrings #-}

module Workflow.Core.M29 where

import Data.Aeson (FromJSON, ToJSON)
import qualified Data.Map.Strict as Map
import Data.Text (Text)
import qualified Data.Text as Text
import GHC.Generics (Generic)
import qualified Workflow.Core.M28

data RecCore29 = RecCore29
  { _recCore29Id :: Int
  , _recCore29Name :: Text
  , _recCore29Tags :: [Text]
  , _recCore29Totals :: Map.Map Text Int
  , _recCore29Parent :: Maybe Int
  }
  deriving (Eq, Show, Generic)

instance FromJSON RecCore29

instance ToJSON RecCore29

data RecCore29Event
  = RecCore29Created RecCore29
  | RecCore29Renamed Int Text
  | RecCore29Tagged Int [Text]
  | RecCore29Removed Int
  deriving (Eq, Show, Generic)

instance FromJSON RecCore29Event

instance ToJSON RecCore29Event

defaultRecCore29 :: RecCore29
defaultRecCore29 =
  RecCore29
    { _recCore29Id = 29
    , _recCore29Name = "bench-salt-0"
    , _recCore29Tags = [Workflow.Core.M28.summaryCore28]
    , _recCore29Totals = Map.fromList [("weight", weightCore29)]
    , _recCore29Parent = Nothing
    }

applyRecCore29 :: RecCore29Event -> RecCore29 -> RecCore29
applyRecCore29 event value = case event of
  RecCore29Created new -> new
  RecCore29Renamed key name | key == _recCore29Id value -> value {_recCore29Name = Text.strip name}
  RecCore29Tagged key tags | key == _recCore29Id value -> value {_recCore29Tags = tags <> _recCore29Tags value}
  RecCore29Removed key | key == _recCore29Id value -> value {_recCore29Parent = Nothing}
  _ -> value

weightCore29 :: Int
weightCore29 = 29 + Workflow.Core.M28.weightCore28

summaryCore29 :: Text
summaryCore29 = Text.intercalate ":" [_recCore29Name defaultRecCore29, Text.pack (show weightCore29)]
