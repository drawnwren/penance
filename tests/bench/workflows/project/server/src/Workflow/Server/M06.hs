{-# LANGUAGE DeriveGeneric #-}
{-# LANGUAGE OverloadedStrings #-}

module Workflow.Server.M06 where

import Data.Aeson (FromJSON, ToJSON)
import qualified Data.Map.Strict as Map
import Data.Text (Text)
import qualified Data.Text as Text
import GHC.Generics (Generic)
import qualified Workflow.Server.M02
import qualified Workflow.Server.M01
import qualified Workflow.Api.M19

data RecServer06 = RecServer06
  { _recServer06Id :: Int
  , _recServer06Name :: Text
  , _recServer06Tags :: [Text]
  , _recServer06Totals :: Map.Map Text Int
  , _recServer06Parent :: Maybe Int
  }
  deriving (Eq, Show, Generic)

instance FromJSON RecServer06

instance ToJSON RecServer06

data RecServer06Event
  = RecServer06Created RecServer06
  | RecServer06Renamed Int Text
  | RecServer06Tagged Int [Text]
  | RecServer06Removed Int
  deriving (Eq, Show, Generic)

instance FromJSON RecServer06Event

instance ToJSON RecServer06Event

defaultRecServer06 :: RecServer06
defaultRecServer06 =
  RecServer06
    { _recServer06Id = 6
    , _recServer06Name = "bench-salt-0"
    , _recServer06Tags = [Workflow.Server.M02.summaryServer02, Workflow.Server.M01.summaryServer01, Workflow.Api.M19.summaryApi19]
    , _recServer06Totals = Map.fromList [("weight", weightServer06)]
    , _recServer06Parent = Nothing
    }

applyRecServer06 :: RecServer06Event -> RecServer06 -> RecServer06
applyRecServer06 event value = case event of
  RecServer06Created new -> new
  RecServer06Renamed key name | key == _recServer06Id value -> value {_recServer06Name = Text.strip name}
  RecServer06Tagged key tags | key == _recServer06Id value -> value {_recServer06Tags = tags <> _recServer06Tags value}
  RecServer06Removed key | key == _recServer06Id value -> value {_recServer06Parent = Nothing}
  _ -> value

weightServer06 :: Int
weightServer06 = 6 + Workflow.Server.M02.weightServer02 + Workflow.Server.M01.weightServer01 + Workflow.Api.M19.weightApi19

summaryServer06 :: Text
summaryServer06 = Text.intercalate ":" [_recServer06Name defaultRecServer06, Text.pack (show weightServer06)]
