{-# LANGUAGE DeriveGeneric #-}
{-# LANGUAGE OverloadedStrings #-}

module Workflow.Domain.M13 where

import Data.Aeson (FromJSON, ToJSON)
import qualified Data.Map.Strict as Map
import Data.Text (Text)
import qualified Data.Text as Text
import GHC.Generics (Generic)
import qualified Workflow.Domain.M12
import qualified Workflow.Core.M40

data RecDomain13 = RecDomain13
  { _recDomain13Id :: Int
  , _recDomain13Name :: Text
  , _recDomain13Tags :: [Text]
  , _recDomain13Totals :: Map.Map Text Int
  , _recDomain13Parent :: Maybe Int
  }
  deriving (Eq, Show, Generic)

instance FromJSON RecDomain13

instance ToJSON RecDomain13

data RecDomain13Event
  = RecDomain13Created RecDomain13
  | RecDomain13Renamed Int Text
  | RecDomain13Tagged Int [Text]
  | RecDomain13Removed Int
  deriving (Eq, Show, Generic)

instance FromJSON RecDomain13Event

instance ToJSON RecDomain13Event

defaultRecDomain13 :: RecDomain13
defaultRecDomain13 =
  RecDomain13
    { _recDomain13Id = 13
    , _recDomain13Name = "bench-salt-0"
    , _recDomain13Tags = [Workflow.Domain.M12.summaryDomain12, Workflow.Core.M40.summaryCore40]
    , _recDomain13Totals = Map.fromList [("weight", weightDomain13)]
    , _recDomain13Parent = Nothing
    }

applyRecDomain13 :: RecDomain13Event -> RecDomain13 -> RecDomain13
applyRecDomain13 event value = case event of
  RecDomain13Created new -> new
  RecDomain13Renamed key name | key == _recDomain13Id value -> value {_recDomain13Name = Text.strip name}
  RecDomain13Tagged key tags | key == _recDomain13Id value -> value {_recDomain13Tags = tags <> _recDomain13Tags value}
  RecDomain13Removed key | key == _recDomain13Id value -> value {_recDomain13Parent = Nothing}
  _ -> value

weightDomain13 :: Int
weightDomain13 = 13 + Workflow.Domain.M12.weightDomain12 + Workflow.Core.M40.weightCore40

summaryDomain13 :: Text
summaryDomain13 = Text.intercalate ":" [_recDomain13Name defaultRecDomain13, Text.pack (show weightDomain13)]
