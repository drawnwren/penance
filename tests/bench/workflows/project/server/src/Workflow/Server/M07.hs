{-# LANGUAGE DeriveGeneric #-}
{-# LANGUAGE OverloadedStrings #-}

module Workflow.Server.M07 where

import Data.Aeson (FromJSON, ToJSON)
import qualified Data.Map.Strict as Map
import Data.Text (Text)
import qualified Data.Text as Text
import GHC.Generics (Generic)
import qualified Workflow.Server.M06
import qualified Workflow.Api.M22

data RecServer07 = RecServer07
  { _recServer07Id :: Int
  , _recServer07Name :: Text
  , _recServer07Tags :: [Text]
  , _recServer07Totals :: Map.Map Text Int
  , _recServer07Parent :: Maybe Int
  }
  deriving (Eq, Show, Generic)

instance FromJSON RecServer07

instance ToJSON RecServer07

data RecServer07Event
  = RecServer07Created RecServer07
  | RecServer07Renamed Int Text
  | RecServer07Tagged Int [Text]
  | RecServer07Removed Int
  deriving (Eq, Show, Generic)

instance FromJSON RecServer07Event

instance ToJSON RecServer07Event

defaultRecServer07 :: RecServer07
defaultRecServer07 =
  RecServer07
    { _recServer07Id = 7
    , _recServer07Name = "bench-salt-0"
    , _recServer07Tags = [Workflow.Server.M06.summaryServer06, Workflow.Api.M22.summaryApi22]
    , _recServer07Totals = Map.fromList [("weight", weightServer07)]
    , _recServer07Parent = Nothing
    }

applyRecServer07 :: RecServer07Event -> RecServer07 -> RecServer07
applyRecServer07 event value = case event of
  RecServer07Created new -> new
  RecServer07Renamed key name | key == _recServer07Id value -> value {_recServer07Name = Text.strip name}
  RecServer07Tagged key tags | key == _recServer07Id value -> value {_recServer07Tags = tags <> _recServer07Tags value}
  RecServer07Removed key | key == _recServer07Id value -> value {_recServer07Parent = Nothing}
  _ -> value

weightServer07 :: Int
weightServer07 = 7 + Workflow.Server.M06.weightServer06 + Workflow.Api.M22.weightApi22

summaryServer07 :: Text
summaryServer07 = Text.intercalate ":" [_recServer07Name defaultRecServer07, Text.pack (show weightServer07)]
