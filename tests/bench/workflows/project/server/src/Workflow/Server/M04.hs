{-# LANGUAGE DeriveGeneric #-}
{-# LANGUAGE OverloadedStrings #-}

module Workflow.Server.M04 where

import Data.Aeson (FromJSON, ToJSON)
import qualified Data.Map.Strict as Map
import Data.Text (Text)
import qualified Data.Text as Text
import GHC.Generics (Generic)
import qualified Workflow.Server.M03
import qualified Workflow.Api.M13

data RecServer04 = RecServer04
  { _recServer04Id :: Int
  , _recServer04Name :: Text
  , _recServer04Tags :: [Text]
  , _recServer04Totals :: Map.Map Text Int
  , _recServer04Parent :: Maybe Int
  }
  deriving (Eq, Show, Generic)

instance FromJSON RecServer04

instance ToJSON RecServer04

data RecServer04Event
  = RecServer04Created RecServer04
  | RecServer04Renamed Int Text
  | RecServer04Tagged Int [Text]
  | RecServer04Removed Int
  deriving (Eq, Show, Generic)

instance FromJSON RecServer04Event

instance ToJSON RecServer04Event

defaultRecServer04 :: RecServer04
defaultRecServer04 =
  RecServer04
    { _recServer04Id = 4
    , _recServer04Name = "bench-salt-0"
    , _recServer04Tags = [Workflow.Server.M03.summaryServer03, Workflow.Api.M13.summaryApi13]
    , _recServer04Totals = Map.fromList [("weight", weightServer04)]
    , _recServer04Parent = Nothing
    }

applyRecServer04 :: RecServer04Event -> RecServer04 -> RecServer04
applyRecServer04 event value = case event of
  RecServer04Created new -> new
  RecServer04Renamed key name | key == _recServer04Id value -> value {_recServer04Name = Text.strip name}
  RecServer04Tagged key tags | key == _recServer04Id value -> value {_recServer04Tags = tags <> _recServer04Tags value}
  RecServer04Removed key | key == _recServer04Id value -> value {_recServer04Parent = Nothing}
  _ -> value

weightServer04 :: Int
weightServer04 = 4 + Workflow.Server.M03.weightServer03 + Workflow.Api.M13.weightApi13

summaryServer04 :: Text
summaryServer04 = Text.intercalate ":" [_recServer04Name defaultRecServer04, Text.pack (show weightServer04)]
