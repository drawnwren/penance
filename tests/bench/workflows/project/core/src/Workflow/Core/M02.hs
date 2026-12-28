{-# LANGUAGE DeriveGeneric #-}
{-# LANGUAGE OverloadedStrings #-}

module Workflow.Core.M02 where

import Data.Aeson (FromJSON, ToJSON)
import qualified Data.Map.Strict as Map
import Data.Text (Text)
import qualified Data.Text as Text
import GHC.Generics (Generic)
import qualified Workflow.Core.M01

data RecCore02 = RecCore02
  { _recCore02Id :: Int
  , _recCore02Name :: Text
  , _recCore02Tags :: [Text]
  , _recCore02Totals :: Map.Map Text Int
  , _recCore02Parent :: Maybe Int
  }
  deriving (Eq, Show, Generic)

instance FromJSON RecCore02

instance ToJSON RecCore02

data RecCore02Event
  = RecCore02Created RecCore02
  | RecCore02Renamed Int Text
  | RecCore02Tagged Int [Text]
  | RecCore02Removed Int
  deriving (Eq, Show, Generic)

instance FromJSON RecCore02Event

instance ToJSON RecCore02Event

defaultRecCore02 :: RecCore02
defaultRecCore02 =
  RecCore02
    { _recCore02Id = 2
    , _recCore02Name = "bench-salt-0"
    , _recCore02Tags = [Workflow.Core.M01.summaryCore01]
    , _recCore02Totals = Map.fromList [("weight", weightCore02)]
    , _recCore02Parent = Nothing
    }

applyRecCore02 :: RecCore02Event -> RecCore02 -> RecCore02
applyRecCore02 event value = case event of
  RecCore02Created new -> new
  RecCore02Renamed key name | key == _recCore02Id value -> value {_recCore02Name = Text.strip name}
  RecCore02Tagged key tags | key == _recCore02Id value -> value {_recCore02Tags = tags <> _recCore02Tags value}
  RecCore02Removed key | key == _recCore02Id value -> value {_recCore02Parent = Nothing}
  _ -> value

weightCore02 :: Int
weightCore02 = 2 + Workflow.Core.M01.weightCore01

summaryCore02 :: Text
summaryCore02 = Text.intercalate ":" [_recCore02Name defaultRecCore02, Text.pack (show weightCore02)]
