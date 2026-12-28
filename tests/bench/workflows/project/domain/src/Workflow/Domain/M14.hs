{-# LANGUAGE DeriveGeneric #-}
{-# LANGUAGE OverloadedStrings #-}

module Workflow.Domain.M14 where

import Data.Aeson (FromJSON, ToJSON)
import qualified Data.Map.Strict as Map
import Data.Text (Text)
import qualified Data.Text as Text
import GHC.Generics (Generic)
import qualified Workflow.Domain.M13
import qualified Workflow.Core.M03

data RecDomain14 = RecDomain14
  { _recDomain14Id :: Int
  , _recDomain14Name :: Text
  , _recDomain14Tags :: [Text]
  , _recDomain14Totals :: Map.Map Text Int
  , _recDomain14Parent :: Maybe Int
  }
  deriving (Eq, Show, Generic)

instance FromJSON RecDomain14

instance ToJSON RecDomain14

data RecDomain14Event
  = RecDomain14Created RecDomain14
  | RecDomain14Renamed Int Text
  | RecDomain14Tagged Int [Text]
  | RecDomain14Removed Int
  deriving (Eq, Show, Generic)

instance FromJSON RecDomain14Event

instance ToJSON RecDomain14Event

defaultRecDomain14 :: RecDomain14
defaultRecDomain14 =
  RecDomain14
    { _recDomain14Id = 14
    , _recDomain14Name = "bench-salt-0"
    , _recDomain14Tags = [Workflow.Domain.M13.summaryDomain13, Workflow.Core.M03.summaryCore03]
    , _recDomain14Totals = Map.fromList [("weight", weightDomain14)]
    , _recDomain14Parent = Nothing
    }

applyRecDomain14 :: RecDomain14Event -> RecDomain14 -> RecDomain14
applyRecDomain14 event value = case event of
  RecDomain14Created new -> new
  RecDomain14Renamed key name | key == _recDomain14Id value -> value {_recDomain14Name = Text.strip name}
  RecDomain14Tagged key tags | key == _recDomain14Id value -> value {_recDomain14Tags = tags <> _recDomain14Tags value}
  RecDomain14Removed key | key == _recDomain14Id value -> value {_recDomain14Parent = Nothing}
  _ -> value

weightDomain14 :: Int
weightDomain14 = 14 + Workflow.Domain.M13.weightDomain13 + Workflow.Core.M03.weightCore03

summaryDomain14 :: Text
summaryDomain14 = Text.intercalate ":" [_recDomain14Name defaultRecDomain14, Text.pack (show weightDomain14)]
