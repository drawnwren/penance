{-# LANGUAGE DeriveGeneric #-}
{-# LANGUAGE OverloadedStrings #-}

module Workflow.Domain.M21 where

import Data.Aeson (FromJSON, ToJSON)
import qualified Data.Map.Strict as Map
import Data.Text (Text)
import qualified Data.Text as Text
import GHC.Generics (Generic)
import qualified Workflow.Domain.M05
import qualified Workflow.Domain.M01
import qualified Workflow.Core.M24

data RecDomain21 = RecDomain21
  { _recDomain21Id :: Int
  , _recDomain21Name :: Text
  , _recDomain21Tags :: [Text]
  , _recDomain21Totals :: Map.Map Text Int
  , _recDomain21Parent :: Maybe Int
  }
  deriving (Eq, Show, Generic)

instance FromJSON RecDomain21

instance ToJSON RecDomain21

data RecDomain21Event
  = RecDomain21Created RecDomain21
  | RecDomain21Renamed Int Text
  | RecDomain21Tagged Int [Text]
  | RecDomain21Removed Int
  deriving (Eq, Show, Generic)

instance FromJSON RecDomain21Event

instance ToJSON RecDomain21Event

defaultRecDomain21 :: RecDomain21
defaultRecDomain21 =
  RecDomain21
    { _recDomain21Id = 21
    , _recDomain21Name = "bench-salt-0"
    , _recDomain21Tags = [Workflow.Domain.M05.summaryDomain05, Workflow.Domain.M01.summaryDomain01, Workflow.Core.M24.summaryCore24]
    , _recDomain21Totals = Map.fromList [("weight", weightDomain21)]
    , _recDomain21Parent = Nothing
    }

applyRecDomain21 :: RecDomain21Event -> RecDomain21 -> RecDomain21
applyRecDomain21 event value = case event of
  RecDomain21Created new -> new
  RecDomain21Renamed key name | key == _recDomain21Id value -> value {_recDomain21Name = Text.strip name}
  RecDomain21Tagged key tags | key == _recDomain21Id value -> value {_recDomain21Tags = tags <> _recDomain21Tags value}
  RecDomain21Removed key | key == _recDomain21Id value -> value {_recDomain21Parent = Nothing}
  _ -> value

weightDomain21 :: Int
weightDomain21 = 21 + Workflow.Domain.M05.weightDomain05 + Workflow.Domain.M01.weightDomain01 + Workflow.Core.M24.weightCore24

summaryDomain21 :: Text
summaryDomain21 = Text.intercalate ":" [_recDomain21Name defaultRecDomain21, Text.pack (show weightDomain21)]
