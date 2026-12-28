{-# LANGUAGE DeriveGeneric #-}
{-# LANGUAGE OverloadedStrings #-}

module Workflow.Core.M24 where

import Data.Aeson (FromJSON, ToJSON)
import qualified Data.Map.Strict as Map
import Data.Text (Text)
import qualified Data.Text as Text
import GHC.Generics (Generic)
import qualified Workflow.Core.M23

data RecCore24 = RecCore24
  { _recCore24Id :: Int
  , _recCore24Name :: Text
  , _recCore24Tags :: [Text]
  , _recCore24Totals :: Map.Map Text Int
  , _recCore24Parent :: Maybe Int
  }
  deriving (Eq, Show, Generic)

instance FromJSON RecCore24

instance ToJSON RecCore24

data RecCore24Event
  = RecCore24Created RecCore24
  | RecCore24Renamed Int Text
  | RecCore24Tagged Int [Text]
  | RecCore24Removed Int
  deriving (Eq, Show, Generic)

instance FromJSON RecCore24Event

instance ToJSON RecCore24Event

defaultRecCore24 :: RecCore24
defaultRecCore24 =
  RecCore24
    { _recCore24Id = 24
    , _recCore24Name = "bench-salt-0"
    , _recCore24Tags = [Workflow.Core.M23.summaryCore23]
    , _recCore24Totals = Map.fromList [("weight", weightCore24)]
    , _recCore24Parent = Nothing
    }

applyRecCore24 :: RecCore24Event -> RecCore24 -> RecCore24
applyRecCore24 event value = case event of
  RecCore24Created new -> new
  RecCore24Renamed key name | key == _recCore24Id value -> value {_recCore24Name = Text.strip name}
  RecCore24Tagged key tags | key == _recCore24Id value -> value {_recCore24Tags = tags <> _recCore24Tags value}
  RecCore24Removed key | key == _recCore24Id value -> value {_recCore24Parent = Nothing}
  _ -> value

weightCore24 :: Int
weightCore24 = 24 + Workflow.Core.M23.weightCore23

summaryCore24 :: Text
summaryCore24 = Text.intercalate ":" [_recCore24Name defaultRecCore24, Text.pack (show weightCore24)]
