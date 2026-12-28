{-# LANGUAGE DeriveGeneric #-}
{-# LANGUAGE OverloadedStrings #-}

module Workflow.Core.M14 where

import Data.Aeson (FromJSON, ToJSON)
import qualified Data.Map.Strict as Map
import Data.Text (Text)
import qualified Data.Text as Text
import GHC.Generics (Generic)
import qualified Workflow.Core.M13

data RecCore14 = RecCore14
  { _recCore14Id :: Int
  , _recCore14Name :: Text
  , _recCore14Tags :: [Text]
  , _recCore14Totals :: Map.Map Text Int
  , _recCore14Parent :: Maybe Int
  }
  deriving (Eq, Show, Generic)

instance FromJSON RecCore14

instance ToJSON RecCore14

data RecCore14Event
  = RecCore14Created RecCore14
  | RecCore14Renamed Int Text
  | RecCore14Tagged Int [Text]
  | RecCore14Removed Int
  deriving (Eq, Show, Generic)

instance FromJSON RecCore14Event

instance ToJSON RecCore14Event

defaultRecCore14 :: RecCore14
defaultRecCore14 =
  RecCore14
    { _recCore14Id = 14
    , _recCore14Name = "bench-salt-0"
    , _recCore14Tags = [Workflow.Core.M13.summaryCore13]
    , _recCore14Totals = Map.fromList [("weight", weightCore14)]
    , _recCore14Parent = Nothing
    }

applyRecCore14 :: RecCore14Event -> RecCore14 -> RecCore14
applyRecCore14 event value = case event of
  RecCore14Created new -> new
  RecCore14Renamed key name | key == _recCore14Id value -> value {_recCore14Name = Text.strip name}
  RecCore14Tagged key tags | key == _recCore14Id value -> value {_recCore14Tags = tags <> _recCore14Tags value}
  RecCore14Removed key | key == _recCore14Id value -> value {_recCore14Parent = Nothing}
  _ -> value

weightCore14 :: Int
weightCore14 = 14 + Workflow.Core.M13.weightCore13

summaryCore14 :: Text
summaryCore14 = Text.intercalate ":" [_recCore14Name defaultRecCore14, Text.pack (show weightCore14)]
