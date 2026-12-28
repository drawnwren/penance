{-# LANGUAGE DeriveGeneric #-}
{-# LANGUAGE OverloadedStrings #-}

module Workflow.Core.M03 where

import Data.Aeson (FromJSON, ToJSON)
import qualified Data.Map.Strict as Map
import Data.Text (Text)
import qualified Data.Text as Text
import GHC.Generics (Generic)
import qualified Workflow.Core.M02

data RecCore03 = RecCore03
  { _recCore03Id :: Int
  , _recCore03Name :: Text
  , _recCore03Tags :: [Text]
  , _recCore03Totals :: Map.Map Text Int
  , _recCore03Parent :: Maybe Int
  }
  deriving (Eq, Show, Generic)

instance FromJSON RecCore03

instance ToJSON RecCore03

data RecCore03Event
  = RecCore03Created RecCore03
  | RecCore03Renamed Int Text
  | RecCore03Tagged Int [Text]
  | RecCore03Removed Int
  deriving (Eq, Show, Generic)

instance FromJSON RecCore03Event

instance ToJSON RecCore03Event

defaultRecCore03 :: RecCore03
defaultRecCore03 =
  RecCore03
    { _recCore03Id = 3
    , _recCore03Name = "bench-salt-0"
    , _recCore03Tags = [Workflow.Core.M02.summaryCore02]
    , _recCore03Totals = Map.fromList [("weight", weightCore03)]
    , _recCore03Parent = Nothing
    }

applyRecCore03 :: RecCore03Event -> RecCore03 -> RecCore03
applyRecCore03 event value = case event of
  RecCore03Created new -> new
  RecCore03Renamed key name | key == _recCore03Id value -> value {_recCore03Name = Text.strip name}
  RecCore03Tagged key tags | key == _recCore03Id value -> value {_recCore03Tags = tags <> _recCore03Tags value}
  RecCore03Removed key | key == _recCore03Id value -> value {_recCore03Parent = Nothing}
  _ -> value

weightCore03 :: Int
weightCore03 = 3 + Workflow.Core.M02.weightCore02

summaryCore03 :: Text
summaryCore03 = Text.intercalate ":" [_recCore03Name defaultRecCore03, Text.pack (show weightCore03)]
