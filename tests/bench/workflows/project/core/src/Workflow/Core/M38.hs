{-# LANGUAGE DeriveGeneric #-}
{-# LANGUAGE OverloadedStrings #-}

module Workflow.Core.M38 where

import Data.Aeson (FromJSON, ToJSON)
import qualified Data.Map.Strict as Map
import Data.Text (Text)
import qualified Data.Text as Text
import GHC.Generics (Generic)
import qualified Workflow.Core.M37

data RecCore38 = RecCore38
  { _recCore38Id :: Int
  , _recCore38Name :: Text
  , _recCore38Tags :: [Text]
  , _recCore38Totals :: Map.Map Text Int
  , _recCore38Parent :: Maybe Int
  }
  deriving (Eq, Show, Generic)

instance FromJSON RecCore38

instance ToJSON RecCore38

data RecCore38Event
  = RecCore38Created RecCore38
  | RecCore38Renamed Int Text
  | RecCore38Tagged Int [Text]
  | RecCore38Removed Int
  deriving (Eq, Show, Generic)

instance FromJSON RecCore38Event

instance ToJSON RecCore38Event

defaultRecCore38 :: RecCore38
defaultRecCore38 =
  RecCore38
    { _recCore38Id = 38
    , _recCore38Name = "bench-salt-0"
    , _recCore38Tags = [Workflow.Core.M37.summaryCore37]
    , _recCore38Totals = Map.fromList [("weight", weightCore38)]
    , _recCore38Parent = Nothing
    }

applyRecCore38 :: RecCore38Event -> RecCore38 -> RecCore38
applyRecCore38 event value = case event of
  RecCore38Created new -> new
  RecCore38Renamed key name | key == _recCore38Id value -> value {_recCore38Name = Text.strip name}
  RecCore38Tagged key tags | key == _recCore38Id value -> value {_recCore38Tags = tags <> _recCore38Tags value}
  RecCore38Removed key | key == _recCore38Id value -> value {_recCore38Parent = Nothing}
  _ -> value

weightCore38 :: Int
weightCore38 = 38 + Workflow.Core.M37.weightCore37

summaryCore38 :: Text
summaryCore38 = Text.intercalate ":" [_recCore38Name defaultRecCore38, Text.pack (show weightCore38)]
