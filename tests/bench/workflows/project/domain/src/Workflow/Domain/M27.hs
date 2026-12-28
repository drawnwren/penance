{-# LANGUAGE DeriveGeneric #-}
{-# LANGUAGE OverloadedStrings #-}

module Workflow.Domain.M27 where

import Data.Aeson (FromJSON, ToJSON)
import qualified Data.Map.Strict as Map
import Data.Text (Text)
import qualified Data.Text as Text
import GHC.Generics (Generic)
import qualified Workflow.Domain.M26
import qualified Workflow.Core.M02

data RecDomain27 = RecDomain27
  { _recDomain27Id :: Int
  , _recDomain27Name :: Text
  , _recDomain27Tags :: [Text]
  , _recDomain27Totals :: Map.Map Text Int
  , _recDomain27Parent :: Maybe Int
  }
  deriving (Eq, Show, Generic)

instance FromJSON RecDomain27

instance ToJSON RecDomain27

data RecDomain27Event
  = RecDomain27Created RecDomain27
  | RecDomain27Renamed Int Text
  | RecDomain27Tagged Int [Text]
  | RecDomain27Removed Int
  deriving (Eq, Show, Generic)

instance FromJSON RecDomain27Event

instance ToJSON RecDomain27Event

defaultRecDomain27 :: RecDomain27
defaultRecDomain27 =
  RecDomain27
    { _recDomain27Id = 27
    , _recDomain27Name = "bench-salt-0"
    , _recDomain27Tags = [Workflow.Domain.M26.summaryDomain26, Workflow.Core.M02.summaryCore02]
    , _recDomain27Totals = Map.fromList [("weight", weightDomain27)]
    , _recDomain27Parent = Nothing
    }

applyRecDomain27 :: RecDomain27Event -> RecDomain27 -> RecDomain27
applyRecDomain27 event value = case event of
  RecDomain27Created new -> new
  RecDomain27Renamed key name | key == _recDomain27Id value -> value {_recDomain27Name = Text.strip name}
  RecDomain27Tagged key tags | key == _recDomain27Id value -> value {_recDomain27Tags = tags <> _recDomain27Tags value}
  RecDomain27Removed key | key == _recDomain27Id value -> value {_recDomain27Parent = Nothing}
  _ -> value

weightDomain27 :: Int
weightDomain27 = 27 + Workflow.Domain.M26.weightDomain26 + Workflow.Core.M02.weightCore02

summaryDomain27 :: Text
summaryDomain27 = Text.intercalate ":" [_recDomain27Name defaultRecDomain27, Text.pack (show weightDomain27)]
