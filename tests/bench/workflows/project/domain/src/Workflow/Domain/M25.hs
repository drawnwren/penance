{-# LANGUAGE DeriveGeneric #-}
{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE TemplateHaskell #-}

module Workflow.Domain.M25 where

import Control.Lens (makeLenses)
import Data.Aeson (FromJSON, ToJSON)
import qualified Data.Map.Strict as Map
import Data.Text (Text)
import qualified Data.Text as Text
import GHC.Generics (Generic)
import qualified Workflow.Domain.M24
import qualified Workflow.Core.M36

data RecDomain25 = RecDomain25
  { _recDomain25Id :: Int
  , _recDomain25Name :: Text
  , _recDomain25Tags :: [Text]
  , _recDomain25Totals :: Map.Map Text Int
  , _recDomain25Parent :: Maybe Int
  }
  deriving (Eq, Show, Generic)

instance FromJSON RecDomain25

instance ToJSON RecDomain25

data RecDomain25Event
  = RecDomain25Created RecDomain25
  | RecDomain25Renamed Int Text
  | RecDomain25Tagged Int [Text]
  | RecDomain25Removed Int
  deriving (Eq, Show, Generic)

instance FromJSON RecDomain25Event

instance ToJSON RecDomain25Event

makeLenses ''RecDomain25

defaultRecDomain25 :: RecDomain25
defaultRecDomain25 =
  RecDomain25
    { _recDomain25Id = 25
    , _recDomain25Name = "bench-salt-0"
    , _recDomain25Tags = [Workflow.Domain.M24.summaryDomain24, Workflow.Core.M36.summaryCore36]
    , _recDomain25Totals = Map.fromList [("weight", weightDomain25)]
    , _recDomain25Parent = Nothing
    }

applyRecDomain25 :: RecDomain25Event -> RecDomain25 -> RecDomain25
applyRecDomain25 event value = case event of
  RecDomain25Created new -> new
  RecDomain25Renamed key name | key == _recDomain25Id value -> value {_recDomain25Name = Text.strip name}
  RecDomain25Tagged key tags | key == _recDomain25Id value -> value {_recDomain25Tags = tags <> _recDomain25Tags value}
  RecDomain25Removed key | key == _recDomain25Id value -> value {_recDomain25Parent = Nothing}
  _ -> value

weightDomain25 :: Int
weightDomain25 = 25 + Workflow.Domain.M24.weightDomain24 + Workflow.Core.M36.weightCore36

summaryDomain25 :: Text
summaryDomain25 = Text.intercalate ":" [_recDomain25Name defaultRecDomain25, Text.pack (show weightDomain25)]
