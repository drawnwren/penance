{-# LANGUAGE DeriveGeneric #-}
{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE TemplateHaskell #-}

module Workflow.Domain.M35 where

import Control.Lens (makeLenses)
import Data.Aeson (FromJSON, ToJSON)
import qualified Data.Map.Strict as Map
import Data.Text (Text)
import qualified Data.Text as Text
import GHC.Generics (Generic)
import qualified Workflow.Domain.M34
import qualified Workflow.Core.M26

data RecDomain35 = RecDomain35
  { _recDomain35Id :: Int
  , _recDomain35Name :: Text
  , _recDomain35Tags :: [Text]
  , _recDomain35Totals :: Map.Map Text Int
  , _recDomain35Parent :: Maybe Int
  }
  deriving (Eq, Show, Generic)

instance FromJSON RecDomain35

instance ToJSON RecDomain35

data RecDomain35Event
  = RecDomain35Created RecDomain35
  | RecDomain35Renamed Int Text
  | RecDomain35Tagged Int [Text]
  | RecDomain35Removed Int
  deriving (Eq, Show, Generic)

instance FromJSON RecDomain35Event

instance ToJSON RecDomain35Event

makeLenses ''RecDomain35

defaultRecDomain35 :: RecDomain35
defaultRecDomain35 =
  RecDomain35
    { _recDomain35Id = 35
    , _recDomain35Name = "bench-salt-0"
    , _recDomain35Tags = [Workflow.Domain.M34.summaryDomain34, Workflow.Core.M26.summaryCore26]
    , _recDomain35Totals = Map.fromList [("weight", weightDomain35)]
    , _recDomain35Parent = Nothing
    }

applyRecDomain35 :: RecDomain35Event -> RecDomain35 -> RecDomain35
applyRecDomain35 event value = case event of
  RecDomain35Created new -> new
  RecDomain35Renamed key name | key == _recDomain35Id value -> value {_recDomain35Name = Text.strip name}
  RecDomain35Tagged key tags | key == _recDomain35Id value -> value {_recDomain35Tags = tags <> _recDomain35Tags value}
  RecDomain35Removed key | key == _recDomain35Id value -> value {_recDomain35Parent = Nothing}
  _ -> value

weightDomain35 :: Int
weightDomain35 = 35 + Workflow.Domain.M34.weightDomain34 + Workflow.Core.M26.weightCore26

summaryDomain35 :: Text
summaryDomain35 = Text.intercalate ":" [_recDomain35Name defaultRecDomain35, Text.pack (show weightDomain35)]
