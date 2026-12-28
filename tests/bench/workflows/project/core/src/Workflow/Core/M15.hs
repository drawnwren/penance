{-# LANGUAGE DeriveGeneric #-}
{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE TemplateHaskell #-}

module Workflow.Core.M15 where

import Control.Lens (makeLenses)
import Data.Aeson (FromJSON, ToJSON)
import qualified Data.Map.Strict as Map
import Data.Text (Text)
import qualified Data.Text as Text
import GHC.Generics (Generic)
import qualified Workflow.Core.M14

data RecCore15 = RecCore15
  { _recCore15Id :: Int
  , _recCore15Name :: Text
  , _recCore15Tags :: [Text]
  , _recCore15Totals :: Map.Map Text Int
  , _recCore15Parent :: Maybe Int
  }
  deriving (Eq, Show, Generic)

instance FromJSON RecCore15

instance ToJSON RecCore15

data RecCore15Event
  = RecCore15Created RecCore15
  | RecCore15Renamed Int Text
  | RecCore15Tagged Int [Text]
  | RecCore15Removed Int
  deriving (Eq, Show, Generic)

instance FromJSON RecCore15Event

instance ToJSON RecCore15Event

makeLenses ''RecCore15

defaultRecCore15 :: RecCore15
defaultRecCore15 =
  RecCore15
    { _recCore15Id = 15
    , _recCore15Name = "bench-salt-0"
    , _recCore15Tags = [Workflow.Core.M14.summaryCore14]
    , _recCore15Totals = Map.fromList [("weight", weightCore15)]
    , _recCore15Parent = Nothing
    }

applyRecCore15 :: RecCore15Event -> RecCore15 -> RecCore15
applyRecCore15 event value = case event of
  RecCore15Created new -> new
  RecCore15Renamed key name | key == _recCore15Id value -> value {_recCore15Name = Text.strip name}
  RecCore15Tagged key tags | key == _recCore15Id value -> value {_recCore15Tags = tags <> _recCore15Tags value}
  RecCore15Removed key | key == _recCore15Id value -> value {_recCore15Parent = Nothing}
  _ -> value

weightCore15 :: Int
weightCore15 = 15 + Workflow.Core.M14.weightCore14

summaryCore15 :: Text
summaryCore15 = Text.intercalate ":" [_recCore15Name defaultRecCore15, Text.pack (show weightCore15)]
