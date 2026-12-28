{-# LANGUAGE DeriveGeneric #-}
{-# LANGUAGE OverloadedStrings #-}

module Workflow.Domain.M03 where

import Data.Aeson (FromJSON, ToJSON)
import qualified Data.Map.Strict as Map
import Data.Text (Text)
import qualified Data.Text as Text
import GHC.Generics (Generic)
import qualified Workflow.Domain.M02
import qualified Workflow.Core.M10

data RecDomain03 = RecDomain03
  { _recDomain03Id :: Int
  , _recDomain03Name :: Text
  , _recDomain03Tags :: [Text]
  , _recDomain03Totals :: Map.Map Text Int
  , _recDomain03Parent :: Maybe Int
  }
  deriving (Eq, Show, Generic)

instance FromJSON RecDomain03

instance ToJSON RecDomain03

data RecDomain03Event
  = RecDomain03Created RecDomain03
  | RecDomain03Renamed Int Text
  | RecDomain03Tagged Int [Text]
  | RecDomain03Removed Int
  deriving (Eq, Show, Generic)

instance FromJSON RecDomain03Event

instance ToJSON RecDomain03Event

defaultRecDomain03 :: RecDomain03
defaultRecDomain03 =
  RecDomain03
    { _recDomain03Id = 3
    , _recDomain03Name = "bench-salt-0"
    , _recDomain03Tags = [Workflow.Domain.M02.summaryDomain02, Workflow.Core.M10.summaryCore10]
    , _recDomain03Totals = Map.fromList [("weight", weightDomain03)]
    , _recDomain03Parent = Nothing
    }

applyRecDomain03 :: RecDomain03Event -> RecDomain03 -> RecDomain03
applyRecDomain03 event value = case event of
  RecDomain03Created new -> new
  RecDomain03Renamed key name | key == _recDomain03Id value -> value {_recDomain03Name = Text.strip name}
  RecDomain03Tagged key tags | key == _recDomain03Id value -> value {_recDomain03Tags = tags <> _recDomain03Tags value}
  RecDomain03Removed key | key == _recDomain03Id value -> value {_recDomain03Parent = Nothing}
  _ -> value

weightDomain03 :: Int
weightDomain03 = 3 + Workflow.Domain.M02.weightDomain02 + Workflow.Core.M10.weightCore10

summaryDomain03 :: Text
summaryDomain03 = Text.intercalate ":" [_recDomain03Name defaultRecDomain03, Text.pack (show weightDomain03)]
