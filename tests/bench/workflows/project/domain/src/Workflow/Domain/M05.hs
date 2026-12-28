{-# LANGUAGE DeriveGeneric #-}
{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE TemplateHaskell #-}

module Workflow.Domain.M05 where

import Control.Lens (makeLenses)
import Data.Aeson (FromJSON, ToJSON)
import qualified Data.Map.Strict as Map
import Data.Text (Text)
import qualified Data.Text as Text
import GHC.Generics (Generic)
import qualified Workflow.Domain.M04
import qualified Workflow.Core.M16

data RecDomain05 = RecDomain05
  { _recDomain05Id :: Int
  , _recDomain05Name :: Text
  , _recDomain05Tags :: [Text]
  , _recDomain05Totals :: Map.Map Text Int
  , _recDomain05Parent :: Maybe Int
  }
  deriving (Eq, Show, Generic)

instance FromJSON RecDomain05

instance ToJSON RecDomain05

data RecDomain05Event
  = RecDomain05Created RecDomain05
  | RecDomain05Renamed Int Text
  | RecDomain05Tagged Int [Text]
  | RecDomain05Removed Int
  deriving (Eq, Show, Generic)

instance FromJSON RecDomain05Event

instance ToJSON RecDomain05Event

makeLenses ''RecDomain05

defaultRecDomain05 :: RecDomain05
defaultRecDomain05 =
  RecDomain05
    { _recDomain05Id = 5
    , _recDomain05Name = "bench-salt-0"
    , _recDomain05Tags = [Workflow.Domain.M04.summaryDomain04, Workflow.Core.M16.summaryCore16]
    , _recDomain05Totals = Map.fromList [("weight", weightDomain05)]
    , _recDomain05Parent = Nothing
    }

applyRecDomain05 :: RecDomain05Event -> RecDomain05 -> RecDomain05
applyRecDomain05 event value = case event of
  RecDomain05Created new -> new
  RecDomain05Renamed key name | key == _recDomain05Id value -> value {_recDomain05Name = Text.strip name}
  RecDomain05Tagged key tags | key == _recDomain05Id value -> value {_recDomain05Tags = tags <> _recDomain05Tags value}
  RecDomain05Removed key | key == _recDomain05Id value -> value {_recDomain05Parent = Nothing}
  _ -> value

weightDomain05 :: Int
weightDomain05 = 5 + Workflow.Domain.M04.weightDomain04 + Workflow.Core.M16.weightCore16

summaryDomain05 :: Text
summaryDomain05 = Text.intercalate ":" [_recDomain05Name defaultRecDomain05, Text.pack (show weightDomain05)]
