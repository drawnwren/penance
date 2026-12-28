{-# LANGUAGE DeriveGeneric #-}
{-# LANGUAGE OverloadedStrings #-}

module Workflow.Server.M08 where

import Data.Aeson (FromJSON, ToJSON)
import qualified Data.Map.Strict as Map
import Data.Text (Text)
import qualified Data.Text as Text
import GHC.Generics (Generic)
import qualified Workflow.Server.M07
import qualified Workflow.Api.M25

data RecServer08 = RecServer08
  { _recServer08Id :: Int
  , _recServer08Name :: Text
  , _recServer08Tags :: [Text]
  , _recServer08Totals :: Map.Map Text Int
  , _recServer08Parent :: Maybe Int
  }
  deriving (Eq, Show, Generic)

instance FromJSON RecServer08

instance ToJSON RecServer08

data RecServer08Event
  = RecServer08Created RecServer08
  | RecServer08Renamed Int Text
  | RecServer08Tagged Int [Text]
  | RecServer08Removed Int
  deriving (Eq, Show, Generic)

instance FromJSON RecServer08Event

instance ToJSON RecServer08Event

defaultRecServer08 :: RecServer08
defaultRecServer08 =
  RecServer08
    { _recServer08Id = 8
    , _recServer08Name = "bench-salt-0"
    , _recServer08Tags = [Workflow.Server.M07.summaryServer07, Workflow.Api.M25.summaryApi25]
    , _recServer08Totals = Map.fromList [("weight", weightServer08)]
    , _recServer08Parent = Nothing
    }

applyRecServer08 :: RecServer08Event -> RecServer08 -> RecServer08
applyRecServer08 event value = case event of
  RecServer08Created new -> new
  RecServer08Renamed key name | key == _recServer08Id value -> value {_recServer08Name = Text.strip name}
  RecServer08Tagged key tags | key == _recServer08Id value -> value {_recServer08Tags = tags <> _recServer08Tags value}
  RecServer08Removed key | key == _recServer08Id value -> value {_recServer08Parent = Nothing}
  _ -> value

weightServer08 :: Int
weightServer08 = 8 + Workflow.Server.M07.weightServer07 + Workflow.Api.M25.weightApi25

summaryServer08 :: Text
summaryServer08 = Text.intercalate ":" [_recServer08Name defaultRecServer08, Text.pack (show weightServer08)]
