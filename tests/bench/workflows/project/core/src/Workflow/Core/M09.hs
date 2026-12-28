{-# LANGUAGE DeriveGeneric #-}
{-# LANGUAGE OverloadedStrings #-}

module Workflow.Core.M09 where

import Data.Aeson (FromJSON, ToJSON)
import qualified Data.Map.Strict as Map
import Data.Text (Text)
import qualified Data.Text as Text
import GHC.Generics (Generic)
import qualified Workflow.Core.M08

data RecCore09 = RecCore09
  { _recCore09Id :: Int
  , _recCore09Name :: Text
  , _recCore09Tags :: [Text]
  , _recCore09Totals :: Map.Map Text Int
  , _recCore09Parent :: Maybe Int
  }
  deriving (Eq, Show, Generic)

instance FromJSON RecCore09

instance ToJSON RecCore09

data RecCore09Event
  = RecCore09Created RecCore09
  | RecCore09Renamed Int Text
  | RecCore09Tagged Int [Text]
  | RecCore09Removed Int
  deriving (Eq, Show, Generic)

instance FromJSON RecCore09Event

instance ToJSON RecCore09Event

defaultRecCore09 :: RecCore09
defaultRecCore09 =
  RecCore09
    { _recCore09Id = 9
    , _recCore09Name = "bench-salt-0"
    , _recCore09Tags = [Workflow.Core.M08.summaryCore08]
    , _recCore09Totals = Map.fromList [("weight", weightCore09)]
    , _recCore09Parent = Nothing
    }

applyRecCore09 :: RecCore09Event -> RecCore09 -> RecCore09
applyRecCore09 event value = case event of
  RecCore09Created new -> new
  RecCore09Renamed key name | key == _recCore09Id value -> value {_recCore09Name = Text.strip name}
  RecCore09Tagged key tags | key == _recCore09Id value -> value {_recCore09Tags = tags <> _recCore09Tags value}
  RecCore09Removed key | key == _recCore09Id value -> value {_recCore09Parent = Nothing}
  _ -> value

weightCore09 :: Int
weightCore09 = 9 + Workflow.Core.M08.weightCore08

summaryCore09 :: Text
summaryCore09 = Text.intercalate ":" [_recCore09Name defaultRecCore09, Text.pack (show weightCore09)]
