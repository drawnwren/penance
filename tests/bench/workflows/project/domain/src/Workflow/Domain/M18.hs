{-# LANGUAGE DeriveGeneric #-}
{-# LANGUAGE OverloadedStrings #-}

module Workflow.Domain.M18 where

import Data.Aeson (FromJSON, ToJSON)
import qualified Data.Map.Strict as Map
import Data.Text (Text)
import qualified Data.Text as Text
import GHC.Generics (Generic)
import qualified Workflow.Domain.M17
import qualified Workflow.Core.M15

data RecDomain18 = RecDomain18
  { _recDomain18Id :: Int
  , _recDomain18Name :: Text
  , _recDomain18Tags :: [Text]
  , _recDomain18Totals :: Map.Map Text Int
  , _recDomain18Parent :: Maybe Int
  }
  deriving (Eq, Show, Generic)

instance FromJSON RecDomain18

instance ToJSON RecDomain18

data RecDomain18Event
  = RecDomain18Created RecDomain18
  | RecDomain18Renamed Int Text
  | RecDomain18Tagged Int [Text]
  | RecDomain18Removed Int
  deriving (Eq, Show, Generic)

instance FromJSON RecDomain18Event

instance ToJSON RecDomain18Event

defaultRecDomain18 :: RecDomain18
defaultRecDomain18 =
  RecDomain18
    { _recDomain18Id = 18
    , _recDomain18Name = "bench-salt-0"
    , _recDomain18Tags = [Workflow.Domain.M17.summaryDomain17, Workflow.Core.M15.summaryCore15]
    , _recDomain18Totals = Map.fromList [("weight", weightDomain18)]
    , _recDomain18Parent = Nothing
    }

applyRecDomain18 :: RecDomain18Event -> RecDomain18 -> RecDomain18
applyRecDomain18 event value = case event of
  RecDomain18Created new -> new
  RecDomain18Renamed key name | key == _recDomain18Id value -> value {_recDomain18Name = Text.strip name}
  RecDomain18Tagged key tags | key == _recDomain18Id value -> value {_recDomain18Tags = tags <> _recDomain18Tags value}
  RecDomain18Removed key | key == _recDomain18Id value -> value {_recDomain18Parent = Nothing}
  _ -> value

weightDomain18 :: Int
weightDomain18 = 18 + Workflow.Domain.M17.weightDomain17 + Workflow.Core.M15.weightCore15

summaryDomain18 :: Text
summaryDomain18 = Text.intercalate ":" [_recDomain18Name defaultRecDomain18, Text.pack (show weightDomain18)]
