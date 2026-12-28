{-# LANGUAGE DeriveGeneric #-}
{-# LANGUAGE OverloadedStrings #-}

module Workflow.Domain.M33 where

import Data.Aeson (FromJSON, ToJSON)
import qualified Data.Map.Strict as Map
import Data.Text (Text)
import qualified Data.Text as Text
import GHC.Generics (Generic)
import qualified Workflow.Domain.M32
import qualified Workflow.Core.M20

data RecDomain33 = RecDomain33
  { _recDomain33Id :: Int
  , _recDomain33Name :: Text
  , _recDomain33Tags :: [Text]
  , _recDomain33Totals :: Map.Map Text Int
  , _recDomain33Parent :: Maybe Int
  }
  deriving (Eq, Show, Generic)

instance FromJSON RecDomain33

instance ToJSON RecDomain33

data RecDomain33Event
  = RecDomain33Created RecDomain33
  | RecDomain33Renamed Int Text
  | RecDomain33Tagged Int [Text]
  | RecDomain33Removed Int
  deriving (Eq, Show, Generic)

instance FromJSON RecDomain33Event

instance ToJSON RecDomain33Event

defaultRecDomain33 :: RecDomain33
defaultRecDomain33 =
  RecDomain33
    { _recDomain33Id = 33
    , _recDomain33Name = "bench-salt-0"
    , _recDomain33Tags = [Workflow.Domain.M32.summaryDomain32, Workflow.Core.M20.summaryCore20]
    , _recDomain33Totals = Map.fromList [("weight", weightDomain33)]
    , _recDomain33Parent = Nothing
    }

applyRecDomain33 :: RecDomain33Event -> RecDomain33 -> RecDomain33
applyRecDomain33 event value = case event of
  RecDomain33Created new -> new
  RecDomain33Renamed key name | key == _recDomain33Id value -> value {_recDomain33Name = Text.strip name}
  RecDomain33Tagged key tags | key == _recDomain33Id value -> value {_recDomain33Tags = tags <> _recDomain33Tags value}
  RecDomain33Removed key | key == _recDomain33Id value -> value {_recDomain33Parent = Nothing}
  _ -> value

weightDomain33 :: Int
weightDomain33 = 33 + Workflow.Domain.M32.weightDomain32 + Workflow.Core.M20.weightCore20

summaryDomain33 :: Text
summaryDomain33 = Text.intercalate ":" [_recDomain33Name defaultRecDomain33, Text.pack (show weightDomain33)]
