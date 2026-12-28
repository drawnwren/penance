{-# LANGUAGE DeriveGeneric #-}
{-# LANGUAGE OverloadedStrings #-}

module Workflow.Core.M12 where

import Data.Aeson (FromJSON, ToJSON)
import qualified Data.Map.Strict as Map
import Data.Text (Text)
import qualified Data.Text as Text
import GHC.Generics (Generic)
import qualified Workflow.Core.M11

data RecCore12 = RecCore12
  { _recCore12Id :: Int
  , _recCore12Name :: Text
  , _recCore12Tags :: [Text]
  , _recCore12Totals :: Map.Map Text Int
  , _recCore12Parent :: Maybe Int
  }
  deriving (Eq, Show, Generic)

instance FromJSON RecCore12

instance ToJSON RecCore12

data RecCore12Event
  = RecCore12Created RecCore12
  | RecCore12Renamed Int Text
  | RecCore12Tagged Int [Text]
  | RecCore12Removed Int
  deriving (Eq, Show, Generic)

instance FromJSON RecCore12Event

instance ToJSON RecCore12Event

defaultRecCore12 :: RecCore12
defaultRecCore12 =
  RecCore12
    { _recCore12Id = 12
    , _recCore12Name = "bench-salt-0"
    , _recCore12Tags = [Workflow.Core.M11.summaryCore11]
    , _recCore12Totals = Map.fromList [("weight", weightCore12)]
    , _recCore12Parent = Nothing
    }

applyRecCore12 :: RecCore12Event -> RecCore12 -> RecCore12
applyRecCore12 event value = case event of
  RecCore12Created new -> new
  RecCore12Renamed key name | key == _recCore12Id value -> value {_recCore12Name = Text.strip name}
  RecCore12Tagged key tags | key == _recCore12Id value -> value {_recCore12Tags = tags <> _recCore12Tags value}
  RecCore12Removed key | key == _recCore12Id value -> value {_recCore12Parent = Nothing}
  _ -> value

weightCore12 :: Int
weightCore12 = 12 + Workflow.Core.M11.weightCore11

summaryCore12 :: Text
summaryCore12 = Text.intercalate ":" [_recCore12Name defaultRecCore12, Text.pack (show weightCore12)]
