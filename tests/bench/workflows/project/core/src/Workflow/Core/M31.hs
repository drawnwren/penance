{-# LANGUAGE DeriveGeneric #-}
{-# LANGUAGE OverloadedStrings #-}

module Workflow.Core.M31 where

import Data.Aeson (FromJSON, ToJSON)
import qualified Data.Map.Strict as Map
import Data.Text (Text)
import qualified Data.Text as Text
import GHC.Generics (Generic)
import qualified Workflow.Core.M07
import qualified Workflow.Core.M01

data RecCore31 = RecCore31
  { _recCore31Id :: Int
  , _recCore31Name :: Text
  , _recCore31Tags :: [Text]
  , _recCore31Totals :: Map.Map Text Int
  , _recCore31Parent :: Maybe Int
  }
  deriving (Eq, Show, Generic)

instance FromJSON RecCore31

instance ToJSON RecCore31

data RecCore31Event
  = RecCore31Created RecCore31
  | RecCore31Renamed Int Text
  | RecCore31Tagged Int [Text]
  | RecCore31Removed Int
  deriving (Eq, Show, Generic)

instance FromJSON RecCore31Event

instance ToJSON RecCore31Event

defaultRecCore31 :: RecCore31
defaultRecCore31 =
  RecCore31
    { _recCore31Id = 31
    , _recCore31Name = "bench-salt-0"
    , _recCore31Tags = [Workflow.Core.M07.summaryCore07, Workflow.Core.M01.summaryCore01]
    , _recCore31Totals = Map.fromList [("weight", weightCore31)]
    , _recCore31Parent = Nothing
    }

applyRecCore31 :: RecCore31Event -> RecCore31 -> RecCore31
applyRecCore31 event value = case event of
  RecCore31Created new -> new
  RecCore31Renamed key name | key == _recCore31Id value -> value {_recCore31Name = Text.strip name}
  RecCore31Tagged key tags | key == _recCore31Id value -> value {_recCore31Tags = tags <> _recCore31Tags value}
  RecCore31Removed key | key == _recCore31Id value -> value {_recCore31Parent = Nothing}
  _ -> value

weightCore31 :: Int
weightCore31 = 31 + Workflow.Core.M07.weightCore07 + Workflow.Core.M01.weightCore01

summaryCore31 :: Text
summaryCore31 = Text.intercalate ":" [_recCore31Name defaultRecCore31, Text.pack (show weightCore31)]
