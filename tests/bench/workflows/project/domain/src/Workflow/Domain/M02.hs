{-# LANGUAGE DeriveGeneric #-}
{-# LANGUAGE OverloadedStrings #-}

module Workflow.Domain.M02 where

import Data.Aeson (FromJSON, ToJSON)
import qualified Data.Map.Strict as Map
import Data.Text (Text)
import qualified Data.Text as Text
import GHC.Generics (Generic)
import qualified Workflow.Domain.M01
import qualified Workflow.Core.M07

data RecDomain02 = RecDomain02
  { _recDomain02Id :: Int
  , _recDomain02Name :: Text
  , _recDomain02Tags :: [Text]
  , _recDomain02Totals :: Map.Map Text Int
  , _recDomain02Parent :: Maybe Int
  }
  deriving (Eq, Show, Generic)

instance FromJSON RecDomain02

instance ToJSON RecDomain02

data RecDomain02Event
  = RecDomain02Created RecDomain02
  | RecDomain02Renamed Int Text
  | RecDomain02Tagged Int [Text]
  | RecDomain02Removed Int
  deriving (Eq, Show, Generic)

instance FromJSON RecDomain02Event

instance ToJSON RecDomain02Event

defaultRecDomain02 :: RecDomain02
defaultRecDomain02 =
  RecDomain02
    { _recDomain02Id = 2
    , _recDomain02Name = "bench-salt-0"
    , _recDomain02Tags = [Workflow.Domain.M01.summaryDomain01, Workflow.Core.M07.summaryCore07]
    , _recDomain02Totals = Map.fromList [("weight", weightDomain02)]
    , _recDomain02Parent = Nothing
    }

applyRecDomain02 :: RecDomain02Event -> RecDomain02 -> RecDomain02
applyRecDomain02 event value = case event of
  RecDomain02Created new -> new
  RecDomain02Renamed key name | key == _recDomain02Id value -> value {_recDomain02Name = Text.strip name}
  RecDomain02Tagged key tags | key == _recDomain02Id value -> value {_recDomain02Tags = tags <> _recDomain02Tags value}
  RecDomain02Removed key | key == _recDomain02Id value -> value {_recDomain02Parent = Nothing}
  _ -> value

weightDomain02 :: Int
weightDomain02 = 2 + Workflow.Domain.M01.weightDomain01 + Workflow.Core.M07.weightCore07

summaryDomain02 :: Text
summaryDomain02 = Text.intercalate ":" [_recDomain02Name defaultRecDomain02, Text.pack (show weightDomain02)]
