{-# LANGUAGE DeriveGeneric #-}
{-# LANGUAGE OverloadedStrings #-}

module Workflow.Core.M28 where

import Data.Aeson (FromJSON, ToJSON)
import qualified Data.Map.Strict as Map
import Data.Text (Text)
import qualified Data.Text as Text
import GHC.Generics (Generic)
import qualified Workflow.Core.M27

data RecCore28 = RecCore28
  { _recCore28Id :: Int
  , _recCore28Name :: Text
  , _recCore28Tags :: [Text]
  , _recCore28Totals :: Map.Map Text Int
  , _recCore28Parent :: Maybe Int
  }
  deriving (Eq, Show, Generic)

instance FromJSON RecCore28

instance ToJSON RecCore28

data RecCore28Event
  = RecCore28Created RecCore28
  | RecCore28Renamed Int Text
  | RecCore28Tagged Int [Text]
  | RecCore28Removed Int
  deriving (Eq, Show, Generic)

instance FromJSON RecCore28Event

instance ToJSON RecCore28Event

defaultRecCore28 :: RecCore28
defaultRecCore28 =
  RecCore28
    { _recCore28Id = 28
    , _recCore28Name = "bench-salt-0"
    , _recCore28Tags = [Workflow.Core.M27.summaryCore27]
    , _recCore28Totals = Map.fromList [("weight", weightCore28)]
    , _recCore28Parent = Nothing
    }

applyRecCore28 :: RecCore28Event -> RecCore28 -> RecCore28
applyRecCore28 event value = case event of
  RecCore28Created new -> new
  RecCore28Renamed key name | key == _recCore28Id value -> value {_recCore28Name = Text.strip name}
  RecCore28Tagged key tags | key == _recCore28Id value -> value {_recCore28Tags = tags <> _recCore28Tags value}
  RecCore28Removed key | key == _recCore28Id value -> value {_recCore28Parent = Nothing}
  _ -> value

weightCore28 :: Int
weightCore28 = 28 + Workflow.Core.M27.weightCore27

summaryCore28 :: Text
summaryCore28 = Text.intercalate ":" [_recCore28Name defaultRecCore28, Text.pack (show weightCore28)]
