{-# LANGUAGE DeriveGeneric #-}
{-# LANGUAGE OverloadedStrings #-}

module Workflow.Core.M13 where

import Data.Aeson (FromJSON, ToJSON)
import qualified Data.Map.Strict as Map
import Data.Text (Text)
import qualified Data.Text as Text
import GHC.Generics (Generic)
import qualified Workflow.Core.M12

data RecCore13 = RecCore13
  { _recCore13Id :: Int
  , _recCore13Name :: Text
  , _recCore13Tags :: [Text]
  , _recCore13Totals :: Map.Map Text Int
  , _recCore13Parent :: Maybe Int
  }
  deriving (Eq, Show, Generic)

instance FromJSON RecCore13

instance ToJSON RecCore13

data RecCore13Event
  = RecCore13Created RecCore13
  | RecCore13Renamed Int Text
  | RecCore13Tagged Int [Text]
  | RecCore13Removed Int
  deriving (Eq, Show, Generic)

instance FromJSON RecCore13Event

instance ToJSON RecCore13Event

defaultRecCore13 :: RecCore13
defaultRecCore13 =
  RecCore13
    { _recCore13Id = 13
    , _recCore13Name = "bench-salt-0"
    , _recCore13Tags = [Workflow.Core.M12.summaryCore12]
    , _recCore13Totals = Map.fromList [("weight", weightCore13)]
    , _recCore13Parent = Nothing
    }

applyRecCore13 :: RecCore13Event -> RecCore13 -> RecCore13
applyRecCore13 event value = case event of
  RecCore13Created new -> new
  RecCore13Renamed key name | key == _recCore13Id value -> value {_recCore13Name = Text.strip name}
  RecCore13Tagged key tags | key == _recCore13Id value -> value {_recCore13Tags = tags <> _recCore13Tags value}
  RecCore13Removed key | key == _recCore13Id value -> value {_recCore13Parent = Nothing}
  _ -> value

weightCore13 :: Int
weightCore13 = 13 + Workflow.Core.M12.weightCore12

summaryCore13 :: Text
summaryCore13 = Text.intercalate ":" [_recCore13Name defaultRecCore13, Text.pack (show weightCore13)]
