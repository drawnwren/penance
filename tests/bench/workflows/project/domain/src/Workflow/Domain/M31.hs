{-# LANGUAGE DeriveGeneric #-}
{-# LANGUAGE OverloadedStrings #-}

module Workflow.Domain.M31 where

import Data.Aeson (FromJSON, ToJSON)
import qualified Data.Map.Strict as Map
import Data.Text (Text)
import qualified Data.Text as Text
import GHC.Generics (Generic)
import qualified Workflow.Domain.M07
import qualified Workflow.Domain.M01
import qualified Workflow.Core.M14

data RecDomain31 = RecDomain31
  { _recDomain31Id :: Int
  , _recDomain31Name :: Text
  , _recDomain31Tags :: [Text]
  , _recDomain31Totals :: Map.Map Text Int
  , _recDomain31Parent :: Maybe Int
  }
  deriving (Eq, Show, Generic)

instance FromJSON RecDomain31

instance ToJSON RecDomain31

data RecDomain31Event
  = RecDomain31Created RecDomain31
  | RecDomain31Renamed Int Text
  | RecDomain31Tagged Int [Text]
  | RecDomain31Removed Int
  deriving (Eq, Show, Generic)

instance FromJSON RecDomain31Event

instance ToJSON RecDomain31Event

defaultRecDomain31 :: RecDomain31
defaultRecDomain31 =
  RecDomain31
    { _recDomain31Id = 31
    , _recDomain31Name = "bench-salt-0"
    , _recDomain31Tags = [Workflow.Domain.M07.summaryDomain07, Workflow.Domain.M01.summaryDomain01, Workflow.Core.M14.summaryCore14]
    , _recDomain31Totals = Map.fromList [("weight", weightDomain31)]
    , _recDomain31Parent = Nothing
    }

applyRecDomain31 :: RecDomain31Event -> RecDomain31 -> RecDomain31
applyRecDomain31 event value = case event of
  RecDomain31Created new -> new
  RecDomain31Renamed key name | key == _recDomain31Id value -> value {_recDomain31Name = Text.strip name}
  RecDomain31Tagged key tags | key == _recDomain31Id value -> value {_recDomain31Tags = tags <> _recDomain31Tags value}
  RecDomain31Removed key | key == _recDomain31Id value -> value {_recDomain31Parent = Nothing}
  _ -> value

weightDomain31 :: Int
weightDomain31 = 31 + Workflow.Domain.M07.weightDomain07 + Workflow.Domain.M01.weightDomain01 + Workflow.Core.M14.weightCore14

summaryDomain31 :: Text
summaryDomain31 = Text.intercalate ":" [_recDomain31Name defaultRecDomain31, Text.pack (show weightDomain31)]
