{-# LANGUAGE DeriveGeneric #-}
{-# LANGUAGE OverloadedStrings #-}

module Workflow.Domain.M22 where

import Data.Aeson (FromJSON, ToJSON)
import qualified Data.Map.Strict as Map
import Data.Text (Text)
import qualified Data.Text as Text
import GHC.Generics (Generic)
import qualified Workflow.Domain.M21
import qualified Workflow.Core.M27

data RecDomain22 = RecDomain22
  { _recDomain22Id :: Int
  , _recDomain22Name :: Text
  , _recDomain22Tags :: [Text]
  , _recDomain22Totals :: Map.Map Text Int
  , _recDomain22Parent :: Maybe Int
  }
  deriving (Eq, Show, Generic)

instance FromJSON RecDomain22

instance ToJSON RecDomain22

data RecDomain22Event
  = RecDomain22Created RecDomain22
  | RecDomain22Renamed Int Text
  | RecDomain22Tagged Int [Text]
  | RecDomain22Removed Int
  deriving (Eq, Show, Generic)

instance FromJSON RecDomain22Event

instance ToJSON RecDomain22Event

defaultRecDomain22 :: RecDomain22
defaultRecDomain22 =
  RecDomain22
    { _recDomain22Id = 22
    , _recDomain22Name = "bench-salt-0"
    , _recDomain22Tags = [Workflow.Domain.M21.summaryDomain21, Workflow.Core.M27.summaryCore27]
    , _recDomain22Totals = Map.fromList [("weight", weightDomain22)]
    , _recDomain22Parent = Nothing
    }

applyRecDomain22 :: RecDomain22Event -> RecDomain22 -> RecDomain22
applyRecDomain22 event value = case event of
  RecDomain22Created new -> new
  RecDomain22Renamed key name | key == _recDomain22Id value -> value {_recDomain22Name = Text.strip name}
  RecDomain22Tagged key tags | key == _recDomain22Id value -> value {_recDomain22Tags = tags <> _recDomain22Tags value}
  RecDomain22Removed key | key == _recDomain22Id value -> value {_recDomain22Parent = Nothing}
  _ -> value

weightDomain22 :: Int
weightDomain22 = 22 + Workflow.Domain.M21.weightDomain21 + Workflow.Core.M27.weightCore27

summaryDomain22 :: Text
summaryDomain22 = Text.intercalate ":" [_recDomain22Name defaultRecDomain22, Text.pack (show weightDomain22)]
