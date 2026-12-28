{-# LANGUAGE DeriveGeneric #-}
{-# LANGUAGE OverloadedStrings #-}

module Workflow.Core.M26 where

import Data.Aeson (FromJSON, ToJSON)
import qualified Data.Map.Strict as Map
import Data.Text (Text)
import qualified Data.Text as Text
import GHC.Generics (Generic)
import qualified Workflow.Core.M06
import qualified Workflow.Core.M01

data RecCore26 = RecCore26
  { _recCore26Id :: Int
  , _recCore26Name :: Text
  , _recCore26Tags :: [Text]
  , _recCore26Totals :: Map.Map Text Int
  , _recCore26Parent :: Maybe Int
  }
  deriving (Eq, Show, Generic)

instance FromJSON RecCore26

instance ToJSON RecCore26

data RecCore26Event
  = RecCore26Created RecCore26
  | RecCore26Renamed Int Text
  | RecCore26Tagged Int [Text]
  | RecCore26Removed Int
  deriving (Eq, Show, Generic)

instance FromJSON RecCore26Event

instance ToJSON RecCore26Event

defaultRecCore26 :: RecCore26
defaultRecCore26 =
  RecCore26
    { _recCore26Id = 26
    , _recCore26Name = "bench-salt-0"
    , _recCore26Tags = [Workflow.Core.M06.summaryCore06, Workflow.Core.M01.summaryCore01]
    , _recCore26Totals = Map.fromList [("weight", weightCore26)]
    , _recCore26Parent = Nothing
    }

applyRecCore26 :: RecCore26Event -> RecCore26 -> RecCore26
applyRecCore26 event value = case event of
  RecCore26Created new -> new
  RecCore26Renamed key name | key == _recCore26Id value -> value {_recCore26Name = Text.strip name}
  RecCore26Tagged key tags | key == _recCore26Id value -> value {_recCore26Tags = tags <> _recCore26Tags value}
  RecCore26Removed key | key == _recCore26Id value -> value {_recCore26Parent = Nothing}
  _ -> value

weightCore26 :: Int
weightCore26 = 26 + Workflow.Core.M06.weightCore06 + Workflow.Core.M01.weightCore01

summaryCore26 :: Text
summaryCore26 = Text.intercalate ":" [_recCore26Name defaultRecCore26, Text.pack (show weightCore26)]
