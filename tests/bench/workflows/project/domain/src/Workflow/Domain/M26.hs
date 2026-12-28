{-# LANGUAGE DeriveGeneric #-}
{-# LANGUAGE OverloadedStrings #-}

module Workflow.Domain.M26 where

import Data.Aeson (FromJSON, ToJSON)
import qualified Data.Map.Strict as Map
import Data.Text (Text)
import qualified Data.Text as Text
import GHC.Generics (Generic)
import qualified Workflow.Domain.M06
import qualified Workflow.Domain.M01
import qualified Workflow.Core.M39

data RecDomain26 = RecDomain26
  { _recDomain26Id :: Int
  , _recDomain26Name :: Text
  , _recDomain26Tags :: [Text]
  , _recDomain26Totals :: Map.Map Text Int
  , _recDomain26Parent :: Maybe Int
  }
  deriving (Eq, Show, Generic)

instance FromJSON RecDomain26

instance ToJSON RecDomain26

data RecDomain26Event
  = RecDomain26Created RecDomain26
  | RecDomain26Renamed Int Text
  | RecDomain26Tagged Int [Text]
  | RecDomain26Removed Int
  deriving (Eq, Show, Generic)

instance FromJSON RecDomain26Event

instance ToJSON RecDomain26Event

defaultRecDomain26 :: RecDomain26
defaultRecDomain26 =
  RecDomain26
    { _recDomain26Id = 26
    , _recDomain26Name = "bench-salt-0"
    , _recDomain26Tags = [Workflow.Domain.M06.summaryDomain06, Workflow.Domain.M01.summaryDomain01, Workflow.Core.M39.summaryCore39]
    , _recDomain26Totals = Map.fromList [("weight", weightDomain26)]
    , _recDomain26Parent = Nothing
    }

applyRecDomain26 :: RecDomain26Event -> RecDomain26 -> RecDomain26
applyRecDomain26 event value = case event of
  RecDomain26Created new -> new
  RecDomain26Renamed key name | key == _recDomain26Id value -> value {_recDomain26Name = Text.strip name}
  RecDomain26Tagged key tags | key == _recDomain26Id value -> value {_recDomain26Tags = tags <> _recDomain26Tags value}
  RecDomain26Removed key | key == _recDomain26Id value -> value {_recDomain26Parent = Nothing}
  _ -> value

weightDomain26 :: Int
weightDomain26 = 26 + Workflow.Domain.M06.weightDomain06 + Workflow.Domain.M01.weightDomain01 + Workflow.Core.M39.weightCore39

summaryDomain26 :: Text
summaryDomain26 = Text.intercalate ":" [_recDomain26Name defaultRecDomain26, Text.pack (show weightDomain26)]
