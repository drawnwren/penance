{-# LANGUAGE DeriveGeneric #-}
{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE TemplateHaskell #-}

module Workflow.Domain.M15 where

import Control.Lens (makeLenses)
import Data.Aeson (FromJSON, ToJSON)
import qualified Data.Map.Strict as Map
import Data.Text (Text)
import qualified Data.Text as Text
import GHC.Generics (Generic)
import qualified Workflow.Domain.M14
import qualified Workflow.Core.M06

data RecDomain15 = RecDomain15
  { _recDomain15Id :: Int
  , _recDomain15Name :: Text
  , _recDomain15Tags :: [Text]
  , _recDomain15Totals :: Map.Map Text Int
  , _recDomain15Parent :: Maybe Int
  }
  deriving (Eq, Show, Generic)

instance FromJSON RecDomain15

instance ToJSON RecDomain15

data RecDomain15Event
  = RecDomain15Created RecDomain15
  | RecDomain15Renamed Int Text
  | RecDomain15Tagged Int [Text]
  | RecDomain15Removed Int
  deriving (Eq, Show, Generic)

instance FromJSON RecDomain15Event

instance ToJSON RecDomain15Event

makeLenses ''RecDomain15

defaultRecDomain15 :: RecDomain15
defaultRecDomain15 =
  RecDomain15
    { _recDomain15Id = 15
    , _recDomain15Name = "bench-salt-0"
    , _recDomain15Tags = [Workflow.Domain.M14.summaryDomain14, Workflow.Core.M06.summaryCore06]
    , _recDomain15Totals = Map.fromList [("weight", weightDomain15)]
    , _recDomain15Parent = Nothing
    }

applyRecDomain15 :: RecDomain15Event -> RecDomain15 -> RecDomain15
applyRecDomain15 event value = case event of
  RecDomain15Created new -> new
  RecDomain15Renamed key name | key == _recDomain15Id value -> value {_recDomain15Name = Text.strip name}
  RecDomain15Tagged key tags | key == _recDomain15Id value -> value {_recDomain15Tags = tags <> _recDomain15Tags value}
  RecDomain15Removed key | key == _recDomain15Id value -> value {_recDomain15Parent = Nothing}
  _ -> value

weightDomain15 :: Int
weightDomain15 = 15 + Workflow.Domain.M14.weightDomain14 + Workflow.Core.M06.weightCore06

summaryDomain15 :: Text
summaryDomain15 = Text.intercalate ":" [_recDomain15Name defaultRecDomain15, Text.pack (show weightDomain15)]
