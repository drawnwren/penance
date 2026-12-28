{-# LANGUAGE DeriveGeneric #-}
{-# LANGUAGE OverloadedStrings #-}

module Workflow.Domain.M09 where

import Data.Aeson (FromJSON, ToJSON)
import qualified Data.Map.Strict as Map
import Data.Text (Text)
import qualified Data.Text as Text
import GHC.Generics (Generic)
import qualified Workflow.Domain.M08
import qualified Workflow.Core.M28

data RecDomain09 = RecDomain09
  { _recDomain09Id :: Int
  , _recDomain09Name :: Text
  , _recDomain09Tags :: [Text]
  , _recDomain09Totals :: Map.Map Text Int
  , _recDomain09Parent :: Maybe Int
  }
  deriving (Eq, Show, Generic)

instance FromJSON RecDomain09

instance ToJSON RecDomain09

data RecDomain09Event
  = RecDomain09Created RecDomain09
  | RecDomain09Renamed Int Text
  | RecDomain09Tagged Int [Text]
  | RecDomain09Removed Int
  deriving (Eq, Show, Generic)

instance FromJSON RecDomain09Event

instance ToJSON RecDomain09Event

defaultRecDomain09 :: RecDomain09
defaultRecDomain09 =
  RecDomain09
    { _recDomain09Id = 9
    , _recDomain09Name = "bench-salt-0"
    , _recDomain09Tags = [Workflow.Domain.M08.summaryDomain08, Workflow.Core.M28.summaryCore28]
    , _recDomain09Totals = Map.fromList [("weight", weightDomain09)]
    , _recDomain09Parent = Nothing
    }

applyRecDomain09 :: RecDomain09Event -> RecDomain09 -> RecDomain09
applyRecDomain09 event value = case event of
  RecDomain09Created new -> new
  RecDomain09Renamed key name | key == _recDomain09Id value -> value {_recDomain09Name = Text.strip name}
  RecDomain09Tagged key tags | key == _recDomain09Id value -> value {_recDomain09Tags = tags <> _recDomain09Tags value}
  RecDomain09Removed key | key == _recDomain09Id value -> value {_recDomain09Parent = Nothing}
  _ -> value

weightDomain09 :: Int
weightDomain09 = 9 + Workflow.Domain.M08.weightDomain08 + Workflow.Core.M28.weightCore28

summaryDomain09 :: Text
summaryDomain09 = Text.intercalate ":" [_recDomain09Name defaultRecDomain09, Text.pack (show weightDomain09)]
