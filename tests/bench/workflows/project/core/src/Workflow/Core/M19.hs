{-# LANGUAGE DeriveGeneric #-}
{-# LANGUAGE OverloadedStrings #-}

module Workflow.Core.M19 where

import Data.Aeson (FromJSON, ToJSON)
import qualified Data.Map.Strict as Map
import Data.Text (Text)
import qualified Data.Text as Text
import GHC.Generics (Generic)
import qualified Workflow.Core.M18

data RecCore19 = RecCore19
  { _recCore19Id :: Int
  , _recCore19Name :: Text
  , _recCore19Tags :: [Text]
  , _recCore19Totals :: Map.Map Text Int
  , _recCore19Parent :: Maybe Int
  }
  deriving (Eq, Show, Generic)

instance FromJSON RecCore19

instance ToJSON RecCore19

data RecCore19Event
  = RecCore19Created RecCore19
  | RecCore19Renamed Int Text
  | RecCore19Tagged Int [Text]
  | RecCore19Removed Int
  deriving (Eq, Show, Generic)

instance FromJSON RecCore19Event

instance ToJSON RecCore19Event

defaultRecCore19 :: RecCore19
defaultRecCore19 =
  RecCore19
    { _recCore19Id = 19
    , _recCore19Name = "bench-salt-0"
    , _recCore19Tags = [Workflow.Core.M18.summaryCore18]
    , _recCore19Totals = Map.fromList [("weight", weightCore19)]
    , _recCore19Parent = Nothing
    }

applyRecCore19 :: RecCore19Event -> RecCore19 -> RecCore19
applyRecCore19 event value = case event of
  RecCore19Created new -> new
  RecCore19Renamed key name | key == _recCore19Id value -> value {_recCore19Name = Text.strip name}
  RecCore19Tagged key tags | key == _recCore19Id value -> value {_recCore19Tags = tags <> _recCore19Tags value}
  RecCore19Removed key | key == _recCore19Id value -> value {_recCore19Parent = Nothing}
  _ -> value

weightCore19 :: Int
weightCore19 = 19 + Workflow.Core.M18.weightCore18

summaryCore19 :: Text
summaryCore19 = Text.intercalate ":" [_recCore19Name defaultRecCore19, Text.pack (show weightCore19)]
