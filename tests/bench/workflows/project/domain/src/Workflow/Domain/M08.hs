{-# LANGUAGE DeriveGeneric #-}
{-# LANGUAGE OverloadedStrings #-}

module Workflow.Domain.M08 where

import Data.Aeson (FromJSON, ToJSON)
import qualified Data.Map.Strict as Map
import Data.Text (Text)
import qualified Data.Text as Text
import GHC.Generics (Generic)
import qualified Workflow.Domain.M07
import qualified Workflow.Core.M25

data RecDomain08 = RecDomain08
  { _recDomain08Id :: Int
  , _recDomain08Name :: Text
  , _recDomain08Tags :: [Text]
  , _recDomain08Totals :: Map.Map Text Int
  , _recDomain08Parent :: Maybe Int
  }
  deriving (Eq, Show, Generic)

instance FromJSON RecDomain08

instance ToJSON RecDomain08

data RecDomain08Event
  = RecDomain08Created RecDomain08
  | RecDomain08Renamed Int Text
  | RecDomain08Tagged Int [Text]
  | RecDomain08Removed Int
  deriving (Eq, Show, Generic)

instance FromJSON RecDomain08Event

instance ToJSON RecDomain08Event

defaultRecDomain08 :: RecDomain08
defaultRecDomain08 =
  RecDomain08
    { _recDomain08Id = 8
    , _recDomain08Name = "bench-salt-0"
    , _recDomain08Tags = [Workflow.Domain.M07.summaryDomain07, Workflow.Core.M25.summaryCore25]
    , _recDomain08Totals = Map.fromList [("weight", weightDomain08)]
    , _recDomain08Parent = Nothing
    }

applyRecDomain08 :: RecDomain08Event -> RecDomain08 -> RecDomain08
applyRecDomain08 event value = case event of
  RecDomain08Created new -> new
  RecDomain08Renamed key name | key == _recDomain08Id value -> value {_recDomain08Name = Text.strip name}
  RecDomain08Tagged key tags | key == _recDomain08Id value -> value {_recDomain08Tags = tags <> _recDomain08Tags value}
  RecDomain08Removed key | key == _recDomain08Id value -> value {_recDomain08Parent = Nothing}
  _ -> value

weightDomain08 :: Int
weightDomain08 = 8 + Workflow.Domain.M07.weightDomain07 + Workflow.Core.M25.weightCore25

summaryDomain08 :: Text
summaryDomain08 = Text.intercalate ":" [_recDomain08Name defaultRecDomain08, Text.pack (show weightDomain08)]
