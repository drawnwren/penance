{-# LANGUAGE DeriveGeneric #-}
{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE TemplateHaskell #-}

module Workflow.Domain.M10 where

import Control.Lens (makeLenses)
import Data.Aeson (FromJSON, ToJSON)
import qualified Data.Map.Strict as Map
import Data.Text (Text)
import qualified Data.Text as Text
import GHC.Generics (Generic)
import qualified Workflow.Domain.M09
import qualified Workflow.Core.M31

data RecDomain10 = RecDomain10
  { _recDomain10Id :: Int
  , _recDomain10Name :: Text
  , _recDomain10Tags :: [Text]
  , _recDomain10Totals :: Map.Map Text Int
  , _recDomain10Parent :: Maybe Int
  }
  deriving (Eq, Show, Generic)

instance FromJSON RecDomain10

instance ToJSON RecDomain10

data RecDomain10Event
  = RecDomain10Created RecDomain10
  | RecDomain10Renamed Int Text
  | RecDomain10Tagged Int [Text]
  | RecDomain10Removed Int
  deriving (Eq, Show, Generic)

instance FromJSON RecDomain10Event

instance ToJSON RecDomain10Event

makeLenses ''RecDomain10

defaultRecDomain10 :: RecDomain10
defaultRecDomain10 =
  RecDomain10
    { _recDomain10Id = 10
    , _recDomain10Name = "bench-salt-0"
    , _recDomain10Tags = [Workflow.Domain.M09.summaryDomain09, Workflow.Core.M31.summaryCore31]
    , _recDomain10Totals = Map.fromList [("weight", weightDomain10)]
    , _recDomain10Parent = Nothing
    }

applyRecDomain10 :: RecDomain10Event -> RecDomain10 -> RecDomain10
applyRecDomain10 event value = case event of
  RecDomain10Created new -> new
  RecDomain10Renamed key name | key == _recDomain10Id value -> value {_recDomain10Name = Text.strip name}
  RecDomain10Tagged key tags | key == _recDomain10Id value -> value {_recDomain10Tags = tags <> _recDomain10Tags value}
  RecDomain10Removed key | key == _recDomain10Id value -> value {_recDomain10Parent = Nothing}
  _ -> value

weightDomain10 :: Int
weightDomain10 = 10 + Workflow.Domain.M09.weightDomain09 + Workflow.Core.M31.weightCore31

summaryDomain10 :: Text
summaryDomain10 = Text.intercalate ":" [_recDomain10Name defaultRecDomain10, Text.pack (show weightDomain10)]
