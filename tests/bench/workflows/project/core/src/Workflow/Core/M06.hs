{-# LANGUAGE DeriveGeneric #-}
{-# LANGUAGE OverloadedStrings #-}

module Workflow.Core.M06 where

import Data.Aeson (FromJSON, ToJSON)
import qualified Data.Map.Strict as Map
import Data.Text (Text)
import qualified Data.Text as Text
import GHC.Generics (Generic)
import qualified Workflow.Core.M02
import qualified Workflow.Core.M01

data RecCore06 = RecCore06
  { _recCore06Id :: Int
  , _recCore06Name :: Text
  , _recCore06Tags :: [Text]
  , _recCore06Totals :: Map.Map Text Int
  , _recCore06Parent :: Maybe Int
  }
  deriving (Eq, Show, Generic)

instance FromJSON RecCore06

instance ToJSON RecCore06

data RecCore06Event
  = RecCore06Created RecCore06
  | RecCore06Renamed Int Text
  | RecCore06Tagged Int [Text]
  | RecCore06Removed Int
  deriving (Eq, Show, Generic)

instance FromJSON RecCore06Event

instance ToJSON RecCore06Event

defaultRecCore06 :: RecCore06
defaultRecCore06 =
  RecCore06
    { _recCore06Id = 6
    , _recCore06Name = "bench-salt-0"
    , _recCore06Tags = [Workflow.Core.M02.summaryCore02, Workflow.Core.M01.summaryCore01]
    , _recCore06Totals = Map.fromList [("weight", weightCore06)]
    , _recCore06Parent = Nothing
    }

applyRecCore06 :: RecCore06Event -> RecCore06 -> RecCore06
applyRecCore06 event value = case event of
  RecCore06Created new -> new
  RecCore06Renamed key name | key == _recCore06Id value -> value {_recCore06Name = Text.strip name}
  RecCore06Tagged key tags | key == _recCore06Id value -> value {_recCore06Tags = tags <> _recCore06Tags value}
  RecCore06Removed key | key == _recCore06Id value -> value {_recCore06Parent = Nothing}
  _ -> value

weightCore06 :: Int
weightCore06 = 6 + Workflow.Core.M02.weightCore02 + Workflow.Core.M01.weightCore01

summaryCore06 :: Text
summaryCore06 = Text.intercalate ":" [_recCore06Name defaultRecCore06, Text.pack (show weightCore06)]
