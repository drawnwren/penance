{-# LANGUAGE DeriveGeneric #-}
{-# LANGUAGE OverloadedStrings #-}

module Workflow.Server.M02 where

import Data.Aeson (FromJSON, ToJSON)
import qualified Data.Map.Strict as Map
import Data.Text (Text)
import qualified Data.Text as Text
import GHC.Generics (Generic)
import qualified Workflow.Server.M01
import qualified Workflow.Api.M07

data RecServer02 = RecServer02
  { _recServer02Id :: Int
  , _recServer02Name :: Text
  , _recServer02Tags :: [Text]
  , _recServer02Totals :: Map.Map Text Int
  , _recServer02Parent :: Maybe Int
  }
  deriving (Eq, Show, Generic)

instance FromJSON RecServer02

instance ToJSON RecServer02

data RecServer02Event
  = RecServer02Created RecServer02
  | RecServer02Renamed Int Text
  | RecServer02Tagged Int [Text]
  | RecServer02Removed Int
  deriving (Eq, Show, Generic)

instance FromJSON RecServer02Event

instance ToJSON RecServer02Event

defaultRecServer02 :: RecServer02
defaultRecServer02 =
  RecServer02
    { _recServer02Id = 2
    , _recServer02Name = "bench-salt-0"
    , _recServer02Tags = [Workflow.Server.M01.summaryServer01, Workflow.Api.M07.summaryApi07]
    , _recServer02Totals = Map.fromList [("weight", weightServer02)]
    , _recServer02Parent = Nothing
    }

applyRecServer02 :: RecServer02Event -> RecServer02 -> RecServer02
applyRecServer02 event value = case event of
  RecServer02Created new -> new
  RecServer02Renamed key name | key == _recServer02Id value -> value {_recServer02Name = Text.strip name}
  RecServer02Tagged key tags | key == _recServer02Id value -> value {_recServer02Tags = tags <> _recServer02Tags value}
  RecServer02Removed key | key == _recServer02Id value -> value {_recServer02Parent = Nothing}
  _ -> value

weightServer02 :: Int
weightServer02 = 2 + Workflow.Server.M01.weightServer01 + Workflow.Api.M07.weightApi07

summaryServer02 :: Text
summaryServer02 = Text.intercalate ":" [_recServer02Name defaultRecServer02, Text.pack (show weightServer02)]
