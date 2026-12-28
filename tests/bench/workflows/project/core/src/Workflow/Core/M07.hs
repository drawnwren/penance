{-# LANGUAGE DeriveGeneric #-}
{-# LANGUAGE OverloadedStrings #-}

module Workflow.Core.M07 where

import Data.Aeson (FromJSON, ToJSON)
import qualified Data.Map.Strict as Map
import Data.Text (Text)
import qualified Data.Text as Text
import GHC.Generics (Generic)
import qualified Workflow.Core.M06

data RecCore07 = RecCore07
  { _recCore07Id :: Int
  , _recCore07Name :: Text
  , _recCore07Tags :: [Text]
  , _recCore07Totals :: Map.Map Text Int
  , _recCore07Parent :: Maybe Int
  }
  deriving (Eq, Show, Generic)

instance FromJSON RecCore07

instance ToJSON RecCore07

data RecCore07Event
  = RecCore07Created RecCore07
  | RecCore07Renamed Int Text
  | RecCore07Tagged Int [Text]
  | RecCore07Removed Int
  deriving (Eq, Show, Generic)

instance FromJSON RecCore07Event

instance ToJSON RecCore07Event

defaultRecCore07 :: RecCore07
defaultRecCore07 =
  RecCore07
    { _recCore07Id = 7
    , _recCore07Name = "bench-salt-0"
    , _recCore07Tags = [Workflow.Core.M06.summaryCore06]
    , _recCore07Totals = Map.fromList [("weight", weightCore07)]
    , _recCore07Parent = Nothing
    }

applyRecCore07 :: RecCore07Event -> RecCore07 -> RecCore07
applyRecCore07 event value = case event of
  RecCore07Created new -> new
  RecCore07Renamed key name | key == _recCore07Id value -> value {_recCore07Name = Text.strip name}
  RecCore07Tagged key tags | key == _recCore07Id value -> value {_recCore07Tags = tags <> _recCore07Tags value}
  RecCore07Removed key | key == _recCore07Id value -> value {_recCore07Parent = Nothing}
  _ -> value

weightCore07 :: Int
weightCore07 = 7 + Workflow.Core.M06.weightCore06

summaryCore07 :: Text
summaryCore07 = Text.intercalate ":" [_recCore07Name defaultRecCore07, Text.pack (show weightCore07)]
