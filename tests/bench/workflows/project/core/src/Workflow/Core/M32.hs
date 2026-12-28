{-# LANGUAGE DeriveGeneric #-}
{-# LANGUAGE OverloadedStrings #-}

module Workflow.Core.M32 where

import Data.Aeson (FromJSON, ToJSON)
import qualified Data.Map.Strict as Map
import Data.Text (Text)
import qualified Data.Text as Text
import GHC.Generics (Generic)
import qualified Workflow.Core.M31

data RecCore32 = RecCore32
  { _recCore32Id :: Int
  , _recCore32Name :: Text
  , _recCore32Tags :: [Text]
  , _recCore32Totals :: Map.Map Text Int
  , _recCore32Parent :: Maybe Int
  }
  deriving (Eq, Show, Generic)

instance FromJSON RecCore32

instance ToJSON RecCore32

data RecCore32Event
  = RecCore32Created RecCore32
  | RecCore32Renamed Int Text
  | RecCore32Tagged Int [Text]
  | RecCore32Removed Int
  deriving (Eq, Show, Generic)

instance FromJSON RecCore32Event

instance ToJSON RecCore32Event

defaultRecCore32 :: RecCore32
defaultRecCore32 =
  RecCore32
    { _recCore32Id = 32
    , _recCore32Name = "bench-salt-0"
    , _recCore32Tags = [Workflow.Core.M31.summaryCore31]
    , _recCore32Totals = Map.fromList [("weight", weightCore32)]
    , _recCore32Parent = Nothing
    }

applyRecCore32 :: RecCore32Event -> RecCore32 -> RecCore32
applyRecCore32 event value = case event of
  RecCore32Created new -> new
  RecCore32Renamed key name | key == _recCore32Id value -> value {_recCore32Name = Text.strip name}
  RecCore32Tagged key tags | key == _recCore32Id value -> value {_recCore32Tags = tags <> _recCore32Tags value}
  RecCore32Removed key | key == _recCore32Id value -> value {_recCore32Parent = Nothing}
  _ -> value

weightCore32 :: Int
weightCore32 = 32 + Workflow.Core.M31.weightCore31

summaryCore32 :: Text
summaryCore32 = Text.intercalate ":" [_recCore32Name defaultRecCore32, Text.pack (show weightCore32)]
