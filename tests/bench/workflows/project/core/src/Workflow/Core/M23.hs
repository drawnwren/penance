{-# LANGUAGE DeriveGeneric #-}
{-# LANGUAGE OverloadedStrings #-}

module Workflow.Core.M23 where

import Data.Aeson (FromJSON, ToJSON)
import qualified Data.Map.Strict as Map
import Data.Text (Text)
import qualified Data.Text as Text
import GHC.Generics (Generic)
import qualified Workflow.Core.M22

data RecCore23 = RecCore23
  { _recCore23Id :: Int
  , _recCore23Name :: Text
  , _recCore23Tags :: [Text]
  , _recCore23Totals :: Map.Map Text Int
  , _recCore23Parent :: Maybe Int
  }
  deriving (Eq, Show, Generic)

instance FromJSON RecCore23

instance ToJSON RecCore23

data RecCore23Event
  = RecCore23Created RecCore23
  | RecCore23Renamed Int Text
  | RecCore23Tagged Int [Text]
  | RecCore23Removed Int
  deriving (Eq, Show, Generic)

instance FromJSON RecCore23Event

instance ToJSON RecCore23Event

defaultRecCore23 :: RecCore23
defaultRecCore23 =
  RecCore23
    { _recCore23Id = 23
    , _recCore23Name = "bench-salt-0"
    , _recCore23Tags = [Workflow.Core.M22.summaryCore22]
    , _recCore23Totals = Map.fromList [("weight", weightCore23)]
    , _recCore23Parent = Nothing
    }

applyRecCore23 :: RecCore23Event -> RecCore23 -> RecCore23
applyRecCore23 event value = case event of
  RecCore23Created new -> new
  RecCore23Renamed key name | key == _recCore23Id value -> value {_recCore23Name = Text.strip name}
  RecCore23Tagged key tags | key == _recCore23Id value -> value {_recCore23Tags = tags <> _recCore23Tags value}
  RecCore23Removed key | key == _recCore23Id value -> value {_recCore23Parent = Nothing}
  _ -> value

weightCore23 :: Int
weightCore23 = 23 + Workflow.Core.M22.weightCore22

summaryCore23 :: Text
summaryCore23 = Text.intercalate ":" [_recCore23Name defaultRecCore23, Text.pack (show weightCore23)]
