{-# LANGUAGE DeriveGeneric #-}
{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE TemplateHaskell #-}

module Workflow.Domain.M20 where

import Control.Lens (makeLenses)
import Data.Aeson (FromJSON, ToJSON)
import qualified Data.Map.Strict as Map
import Data.Text (Text)
import qualified Data.Text as Text
import GHC.Generics (Generic)
import qualified Workflow.Domain.M19
import qualified Workflow.Core.M21

data RecDomain20 = RecDomain20
  { _recDomain20Id :: Int
  , _recDomain20Name :: Text
  , _recDomain20Tags :: [Text]
  , _recDomain20Totals :: Map.Map Text Int
  , _recDomain20Parent :: Maybe Int
  }
  deriving (Eq, Show, Generic)

instance FromJSON RecDomain20

instance ToJSON RecDomain20

data RecDomain20Event
  = RecDomain20Created RecDomain20
  | RecDomain20Renamed Int Text
  | RecDomain20Tagged Int [Text]
  | RecDomain20Removed Int
  deriving (Eq, Show, Generic)

instance FromJSON RecDomain20Event

instance ToJSON RecDomain20Event

makeLenses ''RecDomain20

defaultRecDomain20 :: RecDomain20
defaultRecDomain20 =
  RecDomain20
    { _recDomain20Id = 20
    , _recDomain20Name = "bench-salt-0"
    , _recDomain20Tags = [Workflow.Domain.M19.summaryDomain19, Workflow.Core.M21.summaryCore21]
    , _recDomain20Totals = Map.fromList [("weight", weightDomain20)]
    , _recDomain20Parent = Nothing
    }

applyRecDomain20 :: RecDomain20Event -> RecDomain20 -> RecDomain20
applyRecDomain20 event value = case event of
  RecDomain20Created new -> new
  RecDomain20Renamed key name | key == _recDomain20Id value -> value {_recDomain20Name = Text.strip name}
  RecDomain20Tagged key tags | key == _recDomain20Id value -> value {_recDomain20Tags = tags <> _recDomain20Tags value}
  RecDomain20Removed key | key == _recDomain20Id value -> value {_recDomain20Parent = Nothing}
  _ -> value

weightDomain20 :: Int
weightDomain20 = 20 + Workflow.Domain.M19.weightDomain19 + Workflow.Core.M21.weightCore21

summaryDomain20 :: Text
summaryDomain20 = Text.intercalate ":" [_recDomain20Name defaultRecDomain20, Text.pack (show weightDomain20)]
