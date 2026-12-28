{-# LANGUAGE DeriveGeneric #-}
{-# LANGUAGE OverloadedStrings #-}

module Workflow.Domain.M16 where

import Data.Aeson (FromJSON, ToJSON)
import qualified Data.Map.Strict as Map
import Data.Text (Text)
import qualified Data.Text as Text
import GHC.Generics (Generic)
import qualified Workflow.Domain.M04
import qualified Workflow.Domain.M01
import qualified Workflow.Core.M09

data RecDomain16 = RecDomain16
  { _recDomain16Id :: Int
  , _recDomain16Name :: Text
  , _recDomain16Tags :: [Text]
  , _recDomain16Totals :: Map.Map Text Int
  , _recDomain16Parent :: Maybe Int
  }
  deriving (Eq, Show, Generic)

instance FromJSON RecDomain16

instance ToJSON RecDomain16

data RecDomain16Event
  = RecDomain16Created RecDomain16
  | RecDomain16Renamed Int Text
  | RecDomain16Tagged Int [Text]
  | RecDomain16Removed Int
  deriving (Eq, Show, Generic)

instance FromJSON RecDomain16Event

instance ToJSON RecDomain16Event

defaultRecDomain16 :: RecDomain16
defaultRecDomain16 =
  RecDomain16
    { _recDomain16Id = 16
    , _recDomain16Name = "bench-salt-0"
    , _recDomain16Tags = [Workflow.Domain.M04.summaryDomain04, Workflow.Domain.M01.summaryDomain01, Workflow.Core.M09.summaryCore09]
    , _recDomain16Totals = Map.fromList [("weight", weightDomain16)]
    , _recDomain16Parent = Nothing
    }

applyRecDomain16 :: RecDomain16Event -> RecDomain16 -> RecDomain16
applyRecDomain16 event value = case event of
  RecDomain16Created new -> new
  RecDomain16Renamed key name | key == _recDomain16Id value -> value {_recDomain16Name = Text.strip name}
  RecDomain16Tagged key tags | key == _recDomain16Id value -> value {_recDomain16Tags = tags <> _recDomain16Tags value}
  RecDomain16Removed key | key == _recDomain16Id value -> value {_recDomain16Parent = Nothing}
  _ -> value

weightDomain16 :: Int
weightDomain16 = 16 + Workflow.Domain.M04.weightDomain04 + Workflow.Domain.M01.weightDomain01 + Workflow.Core.M09.weightCore09

summaryDomain16 :: Text
summaryDomain16 = Text.intercalate ":" [_recDomain16Name defaultRecDomain16, Text.pack (show weightDomain16)]
