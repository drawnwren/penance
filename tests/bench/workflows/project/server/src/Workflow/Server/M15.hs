{-# LANGUAGE DeriveGeneric #-}
{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE TemplateHaskell #-}

module Workflow.Server.M15 where

import Control.Lens (makeLenses)
import Data.Aeson (FromJSON, ToJSON)
import qualified Data.Map.Strict as Map
import Data.Text (Text)
import qualified Data.Text as Text
import GHC.Generics (Generic)
import qualified Workflow.Server.M14
import qualified Workflow.Api.M21

data RecServer15 = RecServer15
  { _recServer15Id :: Int
  , _recServer15Name :: Text
  , _recServer15Tags :: [Text]
  , _recServer15Totals :: Map.Map Text Int
  , _recServer15Parent :: Maybe Int
  }
  deriving (Eq, Show, Generic)

instance FromJSON RecServer15

instance ToJSON RecServer15

data RecServer15Event
  = RecServer15Created RecServer15
  | RecServer15Renamed Int Text
  | RecServer15Tagged Int [Text]
  | RecServer15Removed Int
  deriving (Eq, Show, Generic)

instance FromJSON RecServer15Event

instance ToJSON RecServer15Event

makeLenses ''RecServer15

defaultRecServer15 :: RecServer15
defaultRecServer15 =
  RecServer15
    { _recServer15Id = 15
    , _recServer15Name = "bench-salt-0"
    , _recServer15Tags = [Workflow.Server.M14.summaryServer14, Workflow.Api.M21.summaryApi21]
    , _recServer15Totals = Map.fromList [("weight", weightServer15)]
    , _recServer15Parent = Nothing
    }

applyRecServer15 :: RecServer15Event -> RecServer15 -> RecServer15
applyRecServer15 event value = case event of
  RecServer15Created new -> new
  RecServer15Renamed key name | key == _recServer15Id value -> value {_recServer15Name = Text.strip name}
  RecServer15Tagged key tags | key == _recServer15Id value -> value {_recServer15Tags = tags <> _recServer15Tags value}
  RecServer15Removed key | key == _recServer15Id value -> value {_recServer15Parent = Nothing}
  _ -> value

weightServer15 :: Int
weightServer15 = 15 + Workflow.Server.M14.weightServer14 + Workflow.Api.M21.weightApi21

summaryServer15 :: Text
summaryServer15 = Text.intercalate ":" [_recServer15Name defaultRecServer15, Text.pack (show weightServer15)]
