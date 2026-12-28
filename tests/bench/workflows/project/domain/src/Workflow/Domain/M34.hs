{-# LANGUAGE DeriveGeneric #-}
{-# LANGUAGE OverloadedStrings #-}

module Workflow.Domain.M34 where

import Data.Aeson (FromJSON, ToJSON)
import qualified Data.Map.Strict as Map
import Data.Text (Text)
import qualified Data.Text as Text
import GHC.Generics (Generic)
import qualified Workflow.Domain.M33
import qualified Workflow.Core.M23

data RecDomain34 = RecDomain34
  { _recDomain34Id :: Int
  , _recDomain34Name :: Text
  , _recDomain34Tags :: [Text]
  , _recDomain34Totals :: Map.Map Text Int
  , _recDomain34Parent :: Maybe Int
  }
  deriving (Eq, Show, Generic)

instance FromJSON RecDomain34

instance ToJSON RecDomain34

data RecDomain34Event
  = RecDomain34Created RecDomain34
  | RecDomain34Renamed Int Text
  | RecDomain34Tagged Int [Text]
  | RecDomain34Removed Int
  deriving (Eq, Show, Generic)

instance FromJSON RecDomain34Event

instance ToJSON RecDomain34Event

defaultRecDomain34 :: RecDomain34
defaultRecDomain34 =
  RecDomain34
    { _recDomain34Id = 34
    , _recDomain34Name = "bench-salt-0"
    , _recDomain34Tags = [Workflow.Domain.M33.summaryDomain33, Workflow.Core.M23.summaryCore23]
    , _recDomain34Totals = Map.fromList [("weight", weightDomain34)]
    , _recDomain34Parent = Nothing
    }

applyRecDomain34 :: RecDomain34Event -> RecDomain34 -> RecDomain34
applyRecDomain34 event value = case event of
  RecDomain34Created new -> new
  RecDomain34Renamed key name | key == _recDomain34Id value -> value {_recDomain34Name = Text.strip name}
  RecDomain34Tagged key tags | key == _recDomain34Id value -> value {_recDomain34Tags = tags <> _recDomain34Tags value}
  RecDomain34Removed key | key == _recDomain34Id value -> value {_recDomain34Parent = Nothing}
  _ -> value

weightDomain34 :: Int
weightDomain34 = 34 + Workflow.Domain.M33.weightDomain33 + Workflow.Core.M23.weightCore23

summaryDomain34 :: Text
summaryDomain34 = Text.intercalate ":" [_recDomain34Name defaultRecDomain34, Text.pack (show weightDomain34)]
