{-# LANGUAGE DeriveGeneric #-}
{-# LANGUAGE OverloadedStrings #-}

module Workflow.Core.M34 where

import Data.Aeson (FromJSON, ToJSON)
import qualified Data.Map.Strict as Map
import Data.Text (Text)
import qualified Data.Text as Text
import GHC.Generics (Generic)
import qualified Workflow.Core.M33

data RecCore34 = RecCore34
  { _recCore34Id :: Int
  , _recCore34Name :: Text
  , _recCore34Tags :: [Text]
  , _recCore34Totals :: Map.Map Text Int
  , _recCore34Parent :: Maybe Int
  }
  deriving (Eq, Show, Generic)

instance FromJSON RecCore34

instance ToJSON RecCore34

data RecCore34Event
  = RecCore34Created RecCore34
  | RecCore34Renamed Int Text
  | RecCore34Tagged Int [Text]
  | RecCore34Removed Int
  deriving (Eq, Show, Generic)

instance FromJSON RecCore34Event

instance ToJSON RecCore34Event

defaultRecCore34 :: RecCore34
defaultRecCore34 =
  RecCore34
    { _recCore34Id = 34
    , _recCore34Name = "bench-salt-0"
    , _recCore34Tags = [Workflow.Core.M33.summaryCore33]
    , _recCore34Totals = Map.fromList [("weight", weightCore34)]
    , _recCore34Parent = Nothing
    }

applyRecCore34 :: RecCore34Event -> RecCore34 -> RecCore34
applyRecCore34 event value = case event of
  RecCore34Created new -> new
  RecCore34Renamed key name | key == _recCore34Id value -> value {_recCore34Name = Text.strip name}
  RecCore34Tagged key tags | key == _recCore34Id value -> value {_recCore34Tags = tags <> _recCore34Tags value}
  RecCore34Removed key | key == _recCore34Id value -> value {_recCore34Parent = Nothing}
  _ -> value

weightCore34 :: Int
weightCore34 = 34 + Workflow.Core.M33.weightCore33

summaryCore34 :: Text
summaryCore34 = Text.intercalate ":" [_recCore34Name defaultRecCore34, Text.pack (show weightCore34)]
