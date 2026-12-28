{-# LANGUAGE DeriveGeneric #-}
{-# LANGUAGE OverloadedStrings #-}

module Workflow.Domain.M07 where

import Data.Aeson (FromJSON, ToJSON)
import qualified Data.Map.Strict as Map
import Data.Text (Text)
import qualified Data.Text as Text
import GHC.Generics (Generic)
import qualified Workflow.Domain.M06
import qualified Workflow.Core.M22

data RecDomain07 = RecDomain07
  { _recDomain07Id :: Int
  , _recDomain07Name :: Text
  , _recDomain07Tags :: [Text]
  , _recDomain07Totals :: Map.Map Text Int
  , _recDomain07Parent :: Maybe Int
  }
  deriving (Eq, Show, Generic)

instance FromJSON RecDomain07

instance ToJSON RecDomain07

data RecDomain07Event
  = RecDomain07Created RecDomain07
  | RecDomain07Renamed Int Text
  | RecDomain07Tagged Int [Text]
  | RecDomain07Removed Int
  deriving (Eq, Show, Generic)

instance FromJSON RecDomain07Event

instance ToJSON RecDomain07Event

defaultRecDomain07 :: RecDomain07
defaultRecDomain07 =
  RecDomain07
    { _recDomain07Id = 7
    , _recDomain07Name = "bench-salt-0"
    , _recDomain07Tags = [Workflow.Domain.M06.summaryDomain06, Workflow.Core.M22.summaryCore22]
    , _recDomain07Totals = Map.fromList [("weight", weightDomain07)]
    , _recDomain07Parent = Nothing
    }

applyRecDomain07 :: RecDomain07Event -> RecDomain07 -> RecDomain07
applyRecDomain07 event value = case event of
  RecDomain07Created new -> new
  RecDomain07Renamed key name | key == _recDomain07Id value -> value {_recDomain07Name = Text.strip name}
  RecDomain07Tagged key tags | key == _recDomain07Id value -> value {_recDomain07Tags = tags <> _recDomain07Tags value}
  RecDomain07Removed key | key == _recDomain07Id value -> value {_recDomain07Parent = Nothing}
  _ -> value

weightDomain07 :: Int
weightDomain07 = 7 + Workflow.Domain.M06.weightDomain06 + Workflow.Core.M22.weightCore22

summaryDomain07 :: Text
summaryDomain07 = Text.intercalate ":" [_recDomain07Name defaultRecDomain07, Text.pack (show weightDomain07)]
