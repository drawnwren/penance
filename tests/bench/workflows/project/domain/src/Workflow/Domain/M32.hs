{-# LANGUAGE DeriveGeneric #-}
{-# LANGUAGE OverloadedStrings #-}

module Workflow.Domain.M32 where

import Data.Aeson (FromJSON, ToJSON)
import qualified Data.Map.Strict as Map
import Data.Text (Text)
import qualified Data.Text as Text
import GHC.Generics (Generic)
import qualified Workflow.Domain.M31
import qualified Workflow.Core.M17

data RecDomain32 = RecDomain32
  { _recDomain32Id :: Int
  , _recDomain32Name :: Text
  , _recDomain32Tags :: [Text]
  , _recDomain32Totals :: Map.Map Text Int
  , _recDomain32Parent :: Maybe Int
  }
  deriving (Eq, Show, Generic)

instance FromJSON RecDomain32

instance ToJSON RecDomain32

data RecDomain32Event
  = RecDomain32Created RecDomain32
  | RecDomain32Renamed Int Text
  | RecDomain32Tagged Int [Text]
  | RecDomain32Removed Int
  deriving (Eq, Show, Generic)

instance FromJSON RecDomain32Event

instance ToJSON RecDomain32Event

defaultRecDomain32 :: RecDomain32
defaultRecDomain32 =
  RecDomain32
    { _recDomain32Id = 32
    , _recDomain32Name = "bench-salt-0"
    , _recDomain32Tags = [Workflow.Domain.M31.summaryDomain31, Workflow.Core.M17.summaryCore17]
    , _recDomain32Totals = Map.fromList [("weight", weightDomain32)]
    , _recDomain32Parent = Nothing
    }

applyRecDomain32 :: RecDomain32Event -> RecDomain32 -> RecDomain32
applyRecDomain32 event value = case event of
  RecDomain32Created new -> new
  RecDomain32Renamed key name | key == _recDomain32Id value -> value {_recDomain32Name = Text.strip name}
  RecDomain32Tagged key tags | key == _recDomain32Id value -> value {_recDomain32Tags = tags <> _recDomain32Tags value}
  RecDomain32Removed key | key == _recDomain32Id value -> value {_recDomain32Parent = Nothing}
  _ -> value

weightDomain32 :: Int
weightDomain32 = 32 + Workflow.Domain.M31.weightDomain31 + Workflow.Core.M17.weightCore17

summaryDomain32 :: Text
summaryDomain32 = Text.intercalate ":" [_recDomain32Name defaultRecDomain32, Text.pack (show weightDomain32)]
