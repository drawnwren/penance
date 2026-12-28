{-# LANGUAGE DeriveGeneric #-}
{-# LANGUAGE OverloadedStrings #-}

module Workflow.Server.M19 where

import Data.Aeson (FromJSON, ToJSON)
import qualified Data.Map.Strict as Map
import Data.Text (Text)
import qualified Data.Text as Text
import GHC.Generics (Generic)
import qualified Workflow.Server.M18
import qualified Workflow.Api.M08

data RecServer19 = RecServer19
  { _recServer19Id :: Int
  , _recServer19Name :: Text
  , _recServer19Tags :: [Text]
  , _recServer19Totals :: Map.Map Text Int
  , _recServer19Parent :: Maybe Int
  }
  deriving (Eq, Show, Generic)

instance FromJSON RecServer19

instance ToJSON RecServer19

data RecServer19Event
  = RecServer19Created RecServer19
  | RecServer19Renamed Int Text
  | RecServer19Tagged Int [Text]
  | RecServer19Removed Int
  deriving (Eq, Show, Generic)

instance FromJSON RecServer19Event

instance ToJSON RecServer19Event

defaultRecServer19 :: RecServer19
defaultRecServer19 =
  RecServer19
    { _recServer19Id = 19
    , _recServer19Name = "bench-salt-0"
    , _recServer19Tags = [Workflow.Server.M18.summaryServer18, Workflow.Api.M08.summaryApi08]
    , _recServer19Totals = Map.fromList [("weight", weightServer19)]
    , _recServer19Parent = Nothing
    }

applyRecServer19 :: RecServer19Event -> RecServer19 -> RecServer19
applyRecServer19 event value = case event of
  RecServer19Created new -> new
  RecServer19Renamed key name | key == _recServer19Id value -> value {_recServer19Name = Text.strip name}
  RecServer19Tagged key tags | key == _recServer19Id value -> value {_recServer19Tags = tags <> _recServer19Tags value}
  RecServer19Removed key | key == _recServer19Id value -> value {_recServer19Parent = Nothing}
  _ -> value

weightServer19 :: Int
weightServer19 = 19 + Workflow.Server.M18.weightServer18 + Workflow.Api.M08.weightApi08

summaryServer19 :: Text
summaryServer19 = Text.intercalate ":" [_recServer19Name defaultRecServer19, Text.pack (show weightServer19)]
