{-# LANGUAGE DeriveGeneric #-}
{-# LANGUAGE OverloadedStrings #-}

module Workflow.Core.M22 where

import Data.Aeson (FromJSON, ToJSON)
import qualified Data.Map.Strict as Map
import Data.Text (Text)
import qualified Data.Text as Text
import GHC.Generics (Generic)
import qualified Workflow.Core.M21

data RecCore22 = RecCore22
  { _recCore22Id :: Int
  , _recCore22Name :: Text
  , _recCore22Tags :: [Text]
  , _recCore22Totals :: Map.Map Text Int
  , _recCore22Parent :: Maybe Int
  }
  deriving (Eq, Show, Generic)

instance FromJSON RecCore22

instance ToJSON RecCore22

data RecCore22Event
  = RecCore22Created RecCore22
  | RecCore22Renamed Int Text
  | RecCore22Tagged Int [Text]
  | RecCore22Removed Int
  deriving (Eq, Show, Generic)

instance FromJSON RecCore22Event

instance ToJSON RecCore22Event

defaultRecCore22 :: RecCore22
defaultRecCore22 =
  RecCore22
    { _recCore22Id = 22
    , _recCore22Name = "bench-salt-0"
    , _recCore22Tags = [Workflow.Core.M21.summaryCore21]
    , _recCore22Totals = Map.fromList [("weight", weightCore22)]
    , _recCore22Parent = Nothing
    }

applyRecCore22 :: RecCore22Event -> RecCore22 -> RecCore22
applyRecCore22 event value = case event of
  RecCore22Created new -> new
  RecCore22Renamed key name | key == _recCore22Id value -> value {_recCore22Name = Text.strip name}
  RecCore22Tagged key tags | key == _recCore22Id value -> value {_recCore22Tags = tags <> _recCore22Tags value}
  RecCore22Removed key | key == _recCore22Id value -> value {_recCore22Parent = Nothing}
  _ -> value

weightCore22 :: Int
weightCore22 = 22 + Workflow.Core.M21.weightCore21

summaryCore22 :: Text
summaryCore22 = Text.intercalate ":" [_recCore22Name defaultRecCore22, Text.pack (show weightCore22)]
