{-# LANGUAGE DeriveGeneric #-}
{-# LANGUAGE OverloadedStrings #-}

module Workflow.Core.M33 where

import Data.Aeson (FromJSON, ToJSON)
import qualified Data.Map.Strict as Map
import Data.Text (Text)
import qualified Data.Text as Text
import GHC.Generics (Generic)
import qualified Workflow.Core.M32

data RecCore33 = RecCore33
  { _recCore33Id :: Int
  , _recCore33Name :: Text
  , _recCore33Tags :: [Text]
  , _recCore33Totals :: Map.Map Text Int
  , _recCore33Parent :: Maybe Int
  }
  deriving (Eq, Show, Generic)

instance FromJSON RecCore33

instance ToJSON RecCore33

data RecCore33Event
  = RecCore33Created RecCore33
  | RecCore33Renamed Int Text
  | RecCore33Tagged Int [Text]
  | RecCore33Removed Int
  deriving (Eq, Show, Generic)

instance FromJSON RecCore33Event

instance ToJSON RecCore33Event

defaultRecCore33 :: RecCore33
defaultRecCore33 =
  RecCore33
    { _recCore33Id = 33
    , _recCore33Name = "bench-salt-0"
    , _recCore33Tags = [Workflow.Core.M32.summaryCore32]
    , _recCore33Totals = Map.fromList [("weight", weightCore33)]
    , _recCore33Parent = Nothing
    }

applyRecCore33 :: RecCore33Event -> RecCore33 -> RecCore33
applyRecCore33 event value = case event of
  RecCore33Created new -> new
  RecCore33Renamed key name | key == _recCore33Id value -> value {_recCore33Name = Text.strip name}
  RecCore33Tagged key tags | key == _recCore33Id value -> value {_recCore33Tags = tags <> _recCore33Tags value}
  RecCore33Removed key | key == _recCore33Id value -> value {_recCore33Parent = Nothing}
  _ -> value

weightCore33 :: Int
weightCore33 = 33 + Workflow.Core.M32.weightCore32

summaryCore33 :: Text
summaryCore33 = Text.intercalate ":" [_recCore33Name defaultRecCore33, Text.pack (show weightCore33)]
