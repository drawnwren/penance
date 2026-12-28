{-# LANGUAGE DeriveGeneric #-}
{-# LANGUAGE OverloadedStrings #-}

module Workflow.Server.M13 where

import Data.Aeson (FromJSON, ToJSON)
import qualified Data.Map.Strict as Map
import Data.Text (Text)
import qualified Data.Text as Text
import GHC.Generics (Generic)
import qualified Workflow.Server.M12
import qualified Workflow.Api.M15

data RecServer13 = RecServer13
  { _recServer13Id :: Int
  , _recServer13Name :: Text
  , _recServer13Tags :: [Text]
  , _recServer13Totals :: Map.Map Text Int
  , _recServer13Parent :: Maybe Int
  }
  deriving (Eq, Show, Generic)

instance FromJSON RecServer13

instance ToJSON RecServer13

data RecServer13Event
  = RecServer13Created RecServer13
  | RecServer13Renamed Int Text
  | RecServer13Tagged Int [Text]
  | RecServer13Removed Int
  deriving (Eq, Show, Generic)

instance FromJSON RecServer13Event

instance ToJSON RecServer13Event

defaultRecServer13 :: RecServer13
defaultRecServer13 =
  RecServer13
    { _recServer13Id = 13
    , _recServer13Name = "bench-salt-0"
    , _recServer13Tags = [Workflow.Server.M12.summaryServer12, Workflow.Api.M15.summaryApi15]
    , _recServer13Totals = Map.fromList [("weight", weightServer13)]
    , _recServer13Parent = Nothing
    }

applyRecServer13 :: RecServer13Event -> RecServer13 -> RecServer13
applyRecServer13 event value = case event of
  RecServer13Created new -> new
  RecServer13Renamed key name | key == _recServer13Id value -> value {_recServer13Name = Text.strip name}
  RecServer13Tagged key tags | key == _recServer13Id value -> value {_recServer13Tags = tags <> _recServer13Tags value}
  RecServer13Removed key | key == _recServer13Id value -> value {_recServer13Parent = Nothing}
  _ -> value

weightServer13 :: Int
weightServer13 = 13 + Workflow.Server.M12.weightServer12 + Workflow.Api.M15.weightApi15

summaryServer13 :: Text
summaryServer13 = Text.intercalate ":" [_recServer13Name defaultRecServer13, Text.pack (show weightServer13)]
