{-# LANGUAGE DeriveGeneric #-}
{-# LANGUAGE OverloadedStrings #-}

module Workflow.Domain.M24 where

import Data.Aeson (FromJSON, ToJSON)
import qualified Data.Map.Strict as Map
import Data.Text (Text)
import qualified Data.Text as Text
import GHC.Generics (Generic)
import qualified Workflow.Domain.M23
import qualified Workflow.Core.M33

data RecDomain24 = RecDomain24
  { _recDomain24Id :: Int
  , _recDomain24Name :: Text
  , _recDomain24Tags :: [Text]
  , _recDomain24Totals :: Map.Map Text Int
  , _recDomain24Parent :: Maybe Int
  }
  deriving (Eq, Show, Generic)

instance FromJSON RecDomain24

instance ToJSON RecDomain24

data RecDomain24Event
  = RecDomain24Created RecDomain24
  | RecDomain24Renamed Int Text
  | RecDomain24Tagged Int [Text]
  | RecDomain24Removed Int
  deriving (Eq, Show, Generic)

instance FromJSON RecDomain24Event

instance ToJSON RecDomain24Event

defaultRecDomain24 :: RecDomain24
defaultRecDomain24 =
  RecDomain24
    { _recDomain24Id = 24
    , _recDomain24Name = "bench-salt-0"
    , _recDomain24Tags = [Workflow.Domain.M23.summaryDomain23, Workflow.Core.M33.summaryCore33]
    , _recDomain24Totals = Map.fromList [("weight", weightDomain24)]
    , _recDomain24Parent = Nothing
    }

applyRecDomain24 :: RecDomain24Event -> RecDomain24 -> RecDomain24
applyRecDomain24 event value = case event of
  RecDomain24Created new -> new
  RecDomain24Renamed key name | key == _recDomain24Id value -> value {_recDomain24Name = Text.strip name}
  RecDomain24Tagged key tags | key == _recDomain24Id value -> value {_recDomain24Tags = tags <> _recDomain24Tags value}
  RecDomain24Removed key | key == _recDomain24Id value -> value {_recDomain24Parent = Nothing}
  _ -> value

weightDomain24 :: Int
weightDomain24 = 24 + Workflow.Domain.M23.weightDomain23 + Workflow.Core.M33.weightCore33

summaryDomain24 :: Text
summaryDomain24 = Text.intercalate ":" [_recDomain24Name defaultRecDomain24, Text.pack (show weightDomain24)]
