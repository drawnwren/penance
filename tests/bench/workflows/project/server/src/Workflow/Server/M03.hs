{-# LANGUAGE DeriveGeneric #-}
{-# LANGUAGE OverloadedStrings #-}

module Workflow.Server.M03 where

import Data.Aeson (FromJSON, ToJSON)
import qualified Data.Map.Strict as Map
import Data.Text (Text)
import qualified Data.Text as Text
import GHC.Generics (Generic)
import qualified Workflow.Server.M02
import qualified Workflow.Api.M10

data RecServer03 = RecServer03
  { _recServer03Id :: Int
  , _recServer03Name :: Text
  , _recServer03Tags :: [Text]
  , _recServer03Totals :: Map.Map Text Int
  , _recServer03Parent :: Maybe Int
  }
  deriving (Eq, Show, Generic)

instance FromJSON RecServer03

instance ToJSON RecServer03

data RecServer03Event
  = RecServer03Created RecServer03
  | RecServer03Renamed Int Text
  | RecServer03Tagged Int [Text]
  | RecServer03Removed Int
  deriving (Eq, Show, Generic)

instance FromJSON RecServer03Event

instance ToJSON RecServer03Event

defaultRecServer03 :: RecServer03
defaultRecServer03 =
  RecServer03
    { _recServer03Id = 3
    , _recServer03Name = "bench-salt-0"
    , _recServer03Tags = [Workflow.Server.M02.summaryServer02, Workflow.Api.M10.summaryApi10]
    , _recServer03Totals = Map.fromList [("weight", weightServer03)]
    , _recServer03Parent = Nothing
    }

applyRecServer03 :: RecServer03Event -> RecServer03 -> RecServer03
applyRecServer03 event value = case event of
  RecServer03Created new -> new
  RecServer03Renamed key name | key == _recServer03Id value -> value {_recServer03Name = Text.strip name}
  RecServer03Tagged key tags | key == _recServer03Id value -> value {_recServer03Tags = tags <> _recServer03Tags value}
  RecServer03Removed key | key == _recServer03Id value -> value {_recServer03Parent = Nothing}
  _ -> value

weightServer03 :: Int
weightServer03 = 3 + Workflow.Server.M02.weightServer02 + Workflow.Api.M10.weightApi10

summaryServer03 :: Text
summaryServer03 = Text.intercalate ":" [_recServer03Name defaultRecServer03, Text.pack (show weightServer03)]
