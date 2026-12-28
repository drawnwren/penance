{-# LANGUAGE DeriveGeneric #-}
{-# LANGUAGE OverloadedStrings #-}

module Workflow.Server.M18 where

import Data.Aeson (FromJSON, ToJSON)
import qualified Data.Map.Strict as Map
import Data.Text (Text)
import qualified Data.Text as Text
import GHC.Generics (Generic)
import qualified Workflow.Server.M17
import qualified Workflow.Api.M05

data RecServer18 = RecServer18
  { _recServer18Id :: Int
  , _recServer18Name :: Text
  , _recServer18Tags :: [Text]
  , _recServer18Totals :: Map.Map Text Int
  , _recServer18Parent :: Maybe Int
  }
  deriving (Eq, Show, Generic)

instance FromJSON RecServer18

instance ToJSON RecServer18

data RecServer18Event
  = RecServer18Created RecServer18
  | RecServer18Renamed Int Text
  | RecServer18Tagged Int [Text]
  | RecServer18Removed Int
  deriving (Eq, Show, Generic)

instance FromJSON RecServer18Event

instance ToJSON RecServer18Event

defaultRecServer18 :: RecServer18
defaultRecServer18 =
  RecServer18
    { _recServer18Id = 18
    , _recServer18Name = "bench-salt-0"
    , _recServer18Tags = [Workflow.Server.M17.summaryServer17, Workflow.Api.M05.summaryApi05]
    , _recServer18Totals = Map.fromList [("weight", weightServer18)]
    , _recServer18Parent = Nothing
    }

applyRecServer18 :: RecServer18Event -> RecServer18 -> RecServer18
applyRecServer18 event value = case event of
  RecServer18Created new -> new
  RecServer18Renamed key name | key == _recServer18Id value -> value {_recServer18Name = Text.strip name}
  RecServer18Tagged key tags | key == _recServer18Id value -> value {_recServer18Tags = tags <> _recServer18Tags value}
  RecServer18Removed key | key == _recServer18Id value -> value {_recServer18Parent = Nothing}
  _ -> value

weightServer18 :: Int
weightServer18 = 18 + Workflow.Server.M17.weightServer17 + Workflow.Api.M05.weightApi05

summaryServer18 :: Text
summaryServer18 = Text.intercalate ":" [_recServer18Name defaultRecServer18, Text.pack (show weightServer18)]
