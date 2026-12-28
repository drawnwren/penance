{-# LANGUAGE DeriveGeneric #-}
{-# LANGUAGE OverloadedStrings #-}

module Workflow.Server.M14 where

import Data.Aeson (FromJSON, ToJSON)
import qualified Data.Map.Strict as Map
import Data.Text (Text)
import qualified Data.Text as Text
import GHC.Generics (Generic)
import qualified Workflow.Server.M13
import qualified Workflow.Api.M18

data RecServer14 = RecServer14
  { _recServer14Id :: Int
  , _recServer14Name :: Text
  , _recServer14Tags :: [Text]
  , _recServer14Totals :: Map.Map Text Int
  , _recServer14Parent :: Maybe Int
  }
  deriving (Eq, Show, Generic)

instance FromJSON RecServer14

instance ToJSON RecServer14

data RecServer14Event
  = RecServer14Created RecServer14
  | RecServer14Renamed Int Text
  | RecServer14Tagged Int [Text]
  | RecServer14Removed Int
  deriving (Eq, Show, Generic)

instance FromJSON RecServer14Event

instance ToJSON RecServer14Event

defaultRecServer14 :: RecServer14
defaultRecServer14 =
  RecServer14
    { _recServer14Id = 14
    , _recServer14Name = "bench-salt-0"
    , _recServer14Tags = [Workflow.Server.M13.summaryServer13, Workflow.Api.M18.summaryApi18]
    , _recServer14Totals = Map.fromList [("weight", weightServer14)]
    , _recServer14Parent = Nothing
    }

applyRecServer14 :: RecServer14Event -> RecServer14 -> RecServer14
applyRecServer14 event value = case event of
  RecServer14Created new -> new
  RecServer14Renamed key name | key == _recServer14Id value -> value {_recServer14Name = Text.strip name}
  RecServer14Tagged key tags | key == _recServer14Id value -> value {_recServer14Tags = tags <> _recServer14Tags value}
  RecServer14Removed key | key == _recServer14Id value -> value {_recServer14Parent = Nothing}
  _ -> value

weightServer14 :: Int
weightServer14 = 14 + Workflow.Server.M13.weightServer13 + Workflow.Api.M18.weightApi18

summaryServer14 :: Text
summaryServer14 = Text.intercalate ":" [_recServer14Name defaultRecServer14, Text.pack (show weightServer14)]
