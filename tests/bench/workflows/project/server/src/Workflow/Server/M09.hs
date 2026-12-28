{-# LANGUAGE DeriveGeneric #-}
{-# LANGUAGE OverloadedStrings #-}

module Workflow.Server.M09 where

import Data.Aeson (FromJSON, ToJSON)
import qualified Data.Map.Strict as Map
import Data.Text (Text)
import qualified Data.Text as Text
import GHC.Generics (Generic)
import qualified Workflow.Server.M08
import qualified Workflow.Api.M03

data RecServer09 = RecServer09
  { _recServer09Id :: Int
  , _recServer09Name :: Text
  , _recServer09Tags :: [Text]
  , _recServer09Totals :: Map.Map Text Int
  , _recServer09Parent :: Maybe Int
  }
  deriving (Eq, Show, Generic)

instance FromJSON RecServer09

instance ToJSON RecServer09

data RecServer09Event
  = RecServer09Created RecServer09
  | RecServer09Renamed Int Text
  | RecServer09Tagged Int [Text]
  | RecServer09Removed Int
  deriving (Eq, Show, Generic)

instance FromJSON RecServer09Event

instance ToJSON RecServer09Event

defaultRecServer09 :: RecServer09
defaultRecServer09 =
  RecServer09
    { _recServer09Id = 9
    , _recServer09Name = "bench-salt-0"
    , _recServer09Tags = [Workflow.Server.M08.summaryServer08, Workflow.Api.M03.summaryApi03]
    , _recServer09Totals = Map.fromList [("weight", weightServer09)]
    , _recServer09Parent = Nothing
    }

applyRecServer09 :: RecServer09Event -> RecServer09 -> RecServer09
applyRecServer09 event value = case event of
  RecServer09Created new -> new
  RecServer09Renamed key name | key == _recServer09Id value -> value {_recServer09Name = Text.strip name}
  RecServer09Tagged key tags | key == _recServer09Id value -> value {_recServer09Tags = tags <> _recServer09Tags value}
  RecServer09Removed key | key == _recServer09Id value -> value {_recServer09Parent = Nothing}
  _ -> value

weightServer09 :: Int
weightServer09 = 9 + Workflow.Server.M08.weightServer08 + Workflow.Api.M03.weightApi03

summaryServer09 :: Text
summaryServer09 = Text.intercalate ":" [_recServer09Name defaultRecServer09, Text.pack (show weightServer09)]
