{-# LANGUAGE DeriveGeneric #-}
{-# LANGUAGE OverloadedStrings #-}

module Workflow.Domain.M23 where

import Data.Aeson (FromJSON, ToJSON)
import qualified Data.Map.Strict as Map
import Data.Text (Text)
import qualified Data.Text as Text
import GHC.Generics (Generic)
import qualified Workflow.Domain.M22
import qualified Workflow.Core.M30

data RecDomain23 = RecDomain23
  { _recDomain23Id :: Int
  , _recDomain23Name :: Text
  , _recDomain23Tags :: [Text]
  , _recDomain23Totals :: Map.Map Text Int
  , _recDomain23Parent :: Maybe Int
  }
  deriving (Eq, Show, Generic)

instance FromJSON RecDomain23

instance ToJSON RecDomain23

data RecDomain23Event
  = RecDomain23Created RecDomain23
  | RecDomain23Renamed Int Text
  | RecDomain23Tagged Int [Text]
  | RecDomain23Removed Int
  deriving (Eq, Show, Generic)

instance FromJSON RecDomain23Event

instance ToJSON RecDomain23Event

defaultRecDomain23 :: RecDomain23
defaultRecDomain23 =
  RecDomain23
    { _recDomain23Id = 23
    , _recDomain23Name = "bench-salt-0"
    , _recDomain23Tags = [Workflow.Domain.M22.summaryDomain22, Workflow.Core.M30.summaryCore30]
    , _recDomain23Totals = Map.fromList [("weight", weightDomain23)]
    , _recDomain23Parent = Nothing
    }

applyRecDomain23 :: RecDomain23Event -> RecDomain23 -> RecDomain23
applyRecDomain23 event value = case event of
  RecDomain23Created new -> new
  RecDomain23Renamed key name | key == _recDomain23Id value -> value {_recDomain23Name = Text.strip name}
  RecDomain23Tagged key tags | key == _recDomain23Id value -> value {_recDomain23Tags = tags <> _recDomain23Tags value}
  RecDomain23Removed key | key == _recDomain23Id value -> value {_recDomain23Parent = Nothing}
  _ -> value

weightDomain23 :: Int
weightDomain23 = 23 + Workflow.Domain.M22.weightDomain22 + Workflow.Core.M30.weightCore30

summaryDomain23 :: Text
summaryDomain23 = Text.intercalate ":" [_recDomain23Name defaultRecDomain23, Text.pack (show weightDomain23)]
