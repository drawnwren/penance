{-# LANGUAGE DeriveGeneric #-}
{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE TemplateHaskell #-}

module Workflow.Core.M25 where

import Control.Lens (makeLenses)
import Data.Aeson (FromJSON, ToJSON)
import qualified Data.Map.Strict as Map
import Data.Text (Text)
import qualified Data.Text as Text
import GHC.Generics (Generic)
import qualified Workflow.Core.M24

data RecCore25 = RecCore25
  { _recCore25Id :: Int
  , _recCore25Name :: Text
  , _recCore25Tags :: [Text]
  , _recCore25Totals :: Map.Map Text Int
  , _recCore25Parent :: Maybe Int
  }
  deriving (Eq, Show, Generic)

instance FromJSON RecCore25

instance ToJSON RecCore25

data RecCore25Event
  = RecCore25Created RecCore25
  | RecCore25Renamed Int Text
  | RecCore25Tagged Int [Text]
  | RecCore25Removed Int
  deriving (Eq, Show, Generic)

instance FromJSON RecCore25Event

instance ToJSON RecCore25Event

makeLenses ''RecCore25

defaultRecCore25 :: RecCore25
defaultRecCore25 =
  RecCore25
    { _recCore25Id = 25
    , _recCore25Name = "bench-salt-0"
    , _recCore25Tags = [Workflow.Core.M24.summaryCore24]
    , _recCore25Totals = Map.fromList [("weight", weightCore25)]
    , _recCore25Parent = Nothing
    }

applyRecCore25 :: RecCore25Event -> RecCore25 -> RecCore25
applyRecCore25 event value = case event of
  RecCore25Created new -> new
  RecCore25Renamed key name | key == _recCore25Id value -> value {_recCore25Name = Text.strip name}
  RecCore25Tagged key tags | key == _recCore25Id value -> value {_recCore25Tags = tags <> _recCore25Tags value}
  RecCore25Removed key | key == _recCore25Id value -> value {_recCore25Parent = Nothing}
  _ -> value

weightCore25 :: Int
weightCore25 = 25 + Workflow.Core.M24.weightCore24

summaryCore25 :: Text
summaryCore25 = Text.intercalate ":" [_recCore25Name defaultRecCore25, Text.pack (show weightCore25)]
