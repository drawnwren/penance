{-# LANGUAGE DeriveGeneric #-}
{-# LANGUAGE OverloadedStrings #-}

module Workflow.Domain.M29 where

import Data.Aeson (FromJSON, ToJSON)
import qualified Data.Map.Strict as Map
import Data.Text (Text)
import qualified Data.Text as Text
import GHC.Generics (Generic)
import qualified Workflow.Domain.M28
import qualified Workflow.Core.M08

data RecDomain29 = RecDomain29
  { _recDomain29Id :: Int
  , _recDomain29Name :: Text
  , _recDomain29Tags :: [Text]
  , _recDomain29Totals :: Map.Map Text Int
  , _recDomain29Parent :: Maybe Int
  }
  deriving (Eq, Show, Generic)

instance FromJSON RecDomain29

instance ToJSON RecDomain29

data RecDomain29Event
  = RecDomain29Created RecDomain29
  | RecDomain29Renamed Int Text
  | RecDomain29Tagged Int [Text]
  | RecDomain29Removed Int
  deriving (Eq, Show, Generic)

instance FromJSON RecDomain29Event

instance ToJSON RecDomain29Event

defaultRecDomain29 :: RecDomain29
defaultRecDomain29 =
  RecDomain29
    { _recDomain29Id = 29
    , _recDomain29Name = "bench-salt-0"
    , _recDomain29Tags = [Workflow.Domain.M28.summaryDomain28, Workflow.Core.M08.summaryCore08]
    , _recDomain29Totals = Map.fromList [("weight", weightDomain29)]
    , _recDomain29Parent = Nothing
    }

applyRecDomain29 :: RecDomain29Event -> RecDomain29 -> RecDomain29
applyRecDomain29 event value = case event of
  RecDomain29Created new -> new
  RecDomain29Renamed key name | key == _recDomain29Id value -> value {_recDomain29Name = Text.strip name}
  RecDomain29Tagged key tags | key == _recDomain29Id value -> value {_recDomain29Tags = tags <> _recDomain29Tags value}
  RecDomain29Removed key | key == _recDomain29Id value -> value {_recDomain29Parent = Nothing}
  _ -> value

weightDomain29 :: Int
weightDomain29 = 29 + Workflow.Domain.M28.weightDomain28 + Workflow.Core.M08.weightCore08

summaryDomain29 :: Text
summaryDomain29 = Text.intercalate ":" [_recDomain29Name defaultRecDomain29, Text.pack (show weightDomain29)]
