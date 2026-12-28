{-# LANGUAGE DeriveGeneric #-}
{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE TemplateHaskell #-}

module Workflow.Core.M05 where

import Control.Lens (makeLenses)
import Data.Aeson (FromJSON, ToJSON)
import qualified Data.Map.Strict as Map
import Data.Text (Text)
import qualified Data.Text as Text
import GHC.Generics (Generic)
import qualified Workflow.Core.M04

data RecCore05 = RecCore05
  { _recCore05Id :: Int
  , _recCore05Name :: Text
  , _recCore05Tags :: [Text]
  , _recCore05Totals :: Map.Map Text Int
  , _recCore05Parent :: Maybe Int
  }
  deriving (Eq, Show, Generic)

instance FromJSON RecCore05

instance ToJSON RecCore05

data RecCore05Event
  = RecCore05Created RecCore05
  | RecCore05Renamed Int Text
  | RecCore05Tagged Int [Text]
  | RecCore05Removed Int
  deriving (Eq, Show, Generic)

instance FromJSON RecCore05Event

instance ToJSON RecCore05Event

makeLenses ''RecCore05

defaultRecCore05 :: RecCore05
defaultRecCore05 =
  RecCore05
    { _recCore05Id = 5
    , _recCore05Name = "bench-salt-0"
    , _recCore05Tags = [Workflow.Core.M04.summaryCore04]
    , _recCore05Totals = Map.fromList [("weight", weightCore05)]
    , _recCore05Parent = Nothing
    }

applyRecCore05 :: RecCore05Event -> RecCore05 -> RecCore05
applyRecCore05 event value = case event of
  RecCore05Created new -> new
  RecCore05Renamed key name | key == _recCore05Id value -> value {_recCore05Name = Text.strip name}
  RecCore05Tagged key tags | key == _recCore05Id value -> value {_recCore05Tags = tags <> _recCore05Tags value}
  RecCore05Removed key | key == _recCore05Id value -> value {_recCore05Parent = Nothing}
  _ -> value

weightCore05 :: Int
weightCore05 = 5 + Workflow.Core.M04.weightCore04

summaryCore05 :: Text
summaryCore05 = Text.intercalate ":" [_recCore05Name defaultRecCore05, Text.pack (show weightCore05)]
