{-# LANGUAGE DeriveGeneric #-}
{-# LANGUAGE OverloadedStrings #-}

module Workflow.Domain.M11 where

import Data.Aeson (FromJSON, ToJSON)
import qualified Data.Map.Strict as Map
import Data.Text (Text)
import qualified Data.Text as Text
import GHC.Generics (Generic)
import qualified Workflow.Domain.M03
import qualified Workflow.Domain.M01
import qualified Workflow.Core.M34

data RecDomain11 = RecDomain11
  { _recDomain11Id :: Int
  , _recDomain11Name :: Text
  , _recDomain11Tags :: [Text]
  , _recDomain11Totals :: Map.Map Text Int
  , _recDomain11Parent :: Maybe Int
  }
  deriving (Eq, Show, Generic)

instance FromJSON RecDomain11

instance ToJSON RecDomain11

data RecDomain11Event
  = RecDomain11Created RecDomain11
  | RecDomain11Renamed Int Text
  | RecDomain11Tagged Int [Text]
  | RecDomain11Removed Int
  deriving (Eq, Show, Generic)

instance FromJSON RecDomain11Event

instance ToJSON RecDomain11Event

defaultRecDomain11 :: RecDomain11
defaultRecDomain11 =
  RecDomain11
    { _recDomain11Id = 11
    , _recDomain11Name = "bench-salt-0"
    , _recDomain11Tags = [Workflow.Domain.M03.summaryDomain03, Workflow.Domain.M01.summaryDomain01, Workflow.Core.M34.summaryCore34]
    , _recDomain11Totals = Map.fromList [("weight", weightDomain11)]
    , _recDomain11Parent = Nothing
    }

applyRecDomain11 :: RecDomain11Event -> RecDomain11 -> RecDomain11
applyRecDomain11 event value = case event of
  RecDomain11Created new -> new
  RecDomain11Renamed key name | key == _recDomain11Id value -> value {_recDomain11Name = Text.strip name}
  RecDomain11Tagged key tags | key == _recDomain11Id value -> value {_recDomain11Tags = tags <> _recDomain11Tags value}
  RecDomain11Removed key | key == _recDomain11Id value -> value {_recDomain11Parent = Nothing}
  _ -> value

weightDomain11 :: Int
weightDomain11 = 11 + Workflow.Domain.M03.weightDomain03 + Workflow.Domain.M01.weightDomain01 + Workflow.Core.M34.weightCore34

summaryDomain11 :: Text
summaryDomain11 = Text.intercalate ":" [_recDomain11Name defaultRecDomain11, Text.pack (show weightDomain11)]
