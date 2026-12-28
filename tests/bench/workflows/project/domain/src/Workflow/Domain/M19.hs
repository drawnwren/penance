{-# LANGUAGE DeriveGeneric #-}
{-# LANGUAGE OverloadedStrings #-}

module Workflow.Domain.M19 where

import Data.Aeson (FromJSON, ToJSON)
import qualified Data.Map.Strict as Map
import Data.Text (Text)
import qualified Data.Text as Text
import GHC.Generics (Generic)
import qualified Workflow.Domain.M18
import qualified Workflow.Core.M18

data RecDomain19 = RecDomain19
  { _recDomain19Id :: Int
  , _recDomain19Name :: Text
  , _recDomain19Tags :: [Text]
  , _recDomain19Totals :: Map.Map Text Int
  , _recDomain19Parent :: Maybe Int
  }
  deriving (Eq, Show, Generic)

instance FromJSON RecDomain19

instance ToJSON RecDomain19

data RecDomain19Event
  = RecDomain19Created RecDomain19
  | RecDomain19Renamed Int Text
  | RecDomain19Tagged Int [Text]
  | RecDomain19Removed Int
  deriving (Eq, Show, Generic)

instance FromJSON RecDomain19Event

instance ToJSON RecDomain19Event

defaultRecDomain19 :: RecDomain19
defaultRecDomain19 =
  RecDomain19
    { _recDomain19Id = 19
    , _recDomain19Name = "bench-salt-0"
    , _recDomain19Tags = [Workflow.Domain.M18.summaryDomain18, Workflow.Core.M18.summaryCore18]
    , _recDomain19Totals = Map.fromList [("weight", weightDomain19)]
    , _recDomain19Parent = Nothing
    }

applyRecDomain19 :: RecDomain19Event -> RecDomain19 -> RecDomain19
applyRecDomain19 event value = case event of
  RecDomain19Created new -> new
  RecDomain19Renamed key name | key == _recDomain19Id value -> value {_recDomain19Name = Text.strip name}
  RecDomain19Tagged key tags | key == _recDomain19Id value -> value {_recDomain19Tags = tags <> _recDomain19Tags value}
  RecDomain19Removed key | key == _recDomain19Id value -> value {_recDomain19Parent = Nothing}
  _ -> value

weightDomain19 :: Int
weightDomain19 = 19 + Workflow.Domain.M18.weightDomain18 + Workflow.Core.M18.weightCore18

summaryDomain19 :: Text
summaryDomain19 = Text.intercalate ":" [_recDomain19Name defaultRecDomain19, Text.pack (show weightDomain19)]
