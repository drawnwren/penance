{-# LANGUAGE DeriveGeneric #-}
{-# LANGUAGE OverloadedStrings #-}

module Workflow.Domain.M12 where

import Data.Aeson (FromJSON, ToJSON)
import qualified Data.Map.Strict as Map
import Data.Text (Text)
import qualified Data.Text as Text
import GHC.Generics (Generic)
import qualified Workflow.Domain.M11
import qualified Workflow.Core.M37

data RecDomain12 = RecDomain12
  { _recDomain12Id :: Int
  , _recDomain12Name :: Text
  , _recDomain12Tags :: [Text]
  , _recDomain12Totals :: Map.Map Text Int
  , _recDomain12Parent :: Maybe Int
  }
  deriving (Eq, Show, Generic)

instance FromJSON RecDomain12

instance ToJSON RecDomain12

data RecDomain12Event
  = RecDomain12Created RecDomain12
  | RecDomain12Renamed Int Text
  | RecDomain12Tagged Int [Text]
  | RecDomain12Removed Int
  deriving (Eq, Show, Generic)

instance FromJSON RecDomain12Event

instance ToJSON RecDomain12Event

defaultRecDomain12 :: RecDomain12
defaultRecDomain12 =
  RecDomain12
    { _recDomain12Id = 12
    , _recDomain12Name = "bench-salt-0"
    , _recDomain12Tags = [Workflow.Domain.M11.summaryDomain11, Workflow.Core.M37.summaryCore37]
    , _recDomain12Totals = Map.fromList [("weight", weightDomain12)]
    , _recDomain12Parent = Nothing
    }

applyRecDomain12 :: RecDomain12Event -> RecDomain12 -> RecDomain12
applyRecDomain12 event value = case event of
  RecDomain12Created new -> new
  RecDomain12Renamed key name | key == _recDomain12Id value -> value {_recDomain12Name = Text.strip name}
  RecDomain12Tagged key tags | key == _recDomain12Id value -> value {_recDomain12Tags = tags <> _recDomain12Tags value}
  RecDomain12Removed key | key == _recDomain12Id value -> value {_recDomain12Parent = Nothing}
  _ -> value

weightDomain12 :: Int
weightDomain12 = 12 + Workflow.Domain.M11.weightDomain11 + Workflow.Core.M37.weightCore37

summaryDomain12 :: Text
summaryDomain12 = Text.intercalate ":" [_recDomain12Name defaultRecDomain12, Text.pack (show weightDomain12)]
