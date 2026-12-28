{-# LANGUAGE DeriveGeneric #-}
{-# LANGUAGE OverloadedStrings #-}

module Workflow.Domain.M06 where

import Data.Aeson (FromJSON, ToJSON)
import qualified Data.Map.Strict as Map
import Data.Text (Text)
import qualified Data.Text as Text
import GHC.Generics (Generic)
import qualified Workflow.Domain.M02
import qualified Workflow.Domain.M01
import qualified Workflow.Core.M19

data RecDomain06 = RecDomain06
  { _recDomain06Id :: Int
  , _recDomain06Name :: Text
  , _recDomain06Tags :: [Text]
  , _recDomain06Totals :: Map.Map Text Int
  , _recDomain06Parent :: Maybe Int
  }
  deriving (Eq, Show, Generic)

instance FromJSON RecDomain06

instance ToJSON RecDomain06

data RecDomain06Event
  = RecDomain06Created RecDomain06
  | RecDomain06Renamed Int Text
  | RecDomain06Tagged Int [Text]
  | RecDomain06Removed Int
  deriving (Eq, Show, Generic)

instance FromJSON RecDomain06Event

instance ToJSON RecDomain06Event

defaultRecDomain06 :: RecDomain06
defaultRecDomain06 =
  RecDomain06
    { _recDomain06Id = 6
    , _recDomain06Name = "bench-salt-0"
    , _recDomain06Tags = [Workflow.Domain.M02.summaryDomain02, Workflow.Domain.M01.summaryDomain01, Workflow.Core.M19.summaryCore19]
    , _recDomain06Totals = Map.fromList [("weight", weightDomain06)]
    , _recDomain06Parent = Nothing
    }

applyRecDomain06 :: RecDomain06Event -> RecDomain06 -> RecDomain06
applyRecDomain06 event value = case event of
  RecDomain06Created new -> new
  RecDomain06Renamed key name | key == _recDomain06Id value -> value {_recDomain06Name = Text.strip name}
  RecDomain06Tagged key tags | key == _recDomain06Id value -> value {_recDomain06Tags = tags <> _recDomain06Tags value}
  RecDomain06Removed key | key == _recDomain06Id value -> value {_recDomain06Parent = Nothing}
  _ -> value

weightDomain06 :: Int
weightDomain06 = 6 + Workflow.Domain.M02.weightDomain02 + Workflow.Domain.M01.weightDomain01 + Workflow.Core.M19.weightCore19

summaryDomain06 :: Text
summaryDomain06 = Text.intercalate ":" [_recDomain06Name defaultRecDomain06, Text.pack (show weightDomain06)]
