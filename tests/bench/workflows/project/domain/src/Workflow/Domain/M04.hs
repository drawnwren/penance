{-# LANGUAGE DeriveGeneric #-}
{-# LANGUAGE OverloadedStrings #-}

module Workflow.Domain.M04 where

import Data.Aeson (FromJSON, ToJSON)
import qualified Data.Map.Strict as Map
import Data.Text (Text)
import qualified Data.Text as Text
import GHC.Generics (Generic)
import qualified Workflow.Domain.M03
import qualified Workflow.Core.M13

data RecDomain04 = RecDomain04
  { _recDomain04Id :: Int
  , _recDomain04Name :: Text
  , _recDomain04Tags :: [Text]
  , _recDomain04Totals :: Map.Map Text Int
  , _recDomain04Parent :: Maybe Int
  }
  deriving (Eq, Show, Generic)

instance FromJSON RecDomain04

instance ToJSON RecDomain04

data RecDomain04Event
  = RecDomain04Created RecDomain04
  | RecDomain04Renamed Int Text
  | RecDomain04Tagged Int [Text]
  | RecDomain04Removed Int
  deriving (Eq, Show, Generic)

instance FromJSON RecDomain04Event

instance ToJSON RecDomain04Event

defaultRecDomain04 :: RecDomain04
defaultRecDomain04 =
  RecDomain04
    { _recDomain04Id = 4
    , _recDomain04Name = "bench-salt-0"
    , _recDomain04Tags = [Workflow.Domain.M03.summaryDomain03, Workflow.Core.M13.summaryCore13]
    , _recDomain04Totals = Map.fromList [("weight", weightDomain04)]
    , _recDomain04Parent = Nothing
    }

applyRecDomain04 :: RecDomain04Event -> RecDomain04 -> RecDomain04
applyRecDomain04 event value = case event of
  RecDomain04Created new -> new
  RecDomain04Renamed key name | key == _recDomain04Id value -> value {_recDomain04Name = Text.strip name}
  RecDomain04Tagged key tags | key == _recDomain04Id value -> value {_recDomain04Tags = tags <> _recDomain04Tags value}
  RecDomain04Removed key | key == _recDomain04Id value -> value {_recDomain04Parent = Nothing}
  _ -> value

weightDomain04 :: Int
weightDomain04 = 4 + Workflow.Domain.M03.weightDomain03 + Workflow.Core.M13.weightCore13

summaryDomain04 :: Text
summaryDomain04 = Text.intercalate ":" [_recDomain04Name defaultRecDomain04, Text.pack (show weightDomain04)]
