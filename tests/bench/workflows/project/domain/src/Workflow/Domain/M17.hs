{-# LANGUAGE DeriveGeneric #-}
{-# LANGUAGE OverloadedStrings #-}

module Workflow.Domain.M17 where

import Data.Aeson (FromJSON, ToJSON)
import qualified Data.Map.Strict as Map
import Data.Text (Text)
import qualified Data.Text as Text
import GHC.Generics (Generic)
import qualified Workflow.Domain.M16
import qualified Workflow.Core.M12

data RecDomain17 = RecDomain17
  { _recDomain17Id :: Int
  , _recDomain17Name :: Text
  , _recDomain17Tags :: [Text]
  , _recDomain17Totals :: Map.Map Text Int
  , _recDomain17Parent :: Maybe Int
  }
  deriving (Eq, Show, Generic)

instance FromJSON RecDomain17

instance ToJSON RecDomain17

data RecDomain17Event
  = RecDomain17Created RecDomain17
  | RecDomain17Renamed Int Text
  | RecDomain17Tagged Int [Text]
  | RecDomain17Removed Int
  deriving (Eq, Show, Generic)

instance FromJSON RecDomain17Event

instance ToJSON RecDomain17Event

defaultRecDomain17 :: RecDomain17
defaultRecDomain17 =
  RecDomain17
    { _recDomain17Id = 17
    , _recDomain17Name = "bench-salt-0"
    , _recDomain17Tags = [Workflow.Domain.M16.summaryDomain16, Workflow.Core.M12.summaryCore12]
    , _recDomain17Totals = Map.fromList [("weight", weightDomain17)]
    , _recDomain17Parent = Nothing
    }

applyRecDomain17 :: RecDomain17Event -> RecDomain17 -> RecDomain17
applyRecDomain17 event value = case event of
  RecDomain17Created new -> new
  RecDomain17Renamed key name | key == _recDomain17Id value -> value {_recDomain17Name = Text.strip name}
  RecDomain17Tagged key tags | key == _recDomain17Id value -> value {_recDomain17Tags = tags <> _recDomain17Tags value}
  RecDomain17Removed key | key == _recDomain17Id value -> value {_recDomain17Parent = Nothing}
  _ -> value

weightDomain17 :: Int
weightDomain17 = 17 + Workflow.Domain.M16.weightDomain16 + Workflow.Core.M12.weightCore12

summaryDomain17 :: Text
summaryDomain17 = Text.intercalate ":" [_recDomain17Name defaultRecDomain17, Text.pack (show weightDomain17)]
