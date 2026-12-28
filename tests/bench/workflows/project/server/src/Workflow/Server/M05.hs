{-# LANGUAGE DeriveGeneric #-}
{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE TemplateHaskell #-}

module Workflow.Server.M05 where

import Control.Lens (makeLenses)
import Data.Aeson (FromJSON, ToJSON)
import qualified Data.Map.Strict as Map
import Data.Text (Text)
import qualified Data.Text as Text
import GHC.Generics (Generic)
import qualified Workflow.Server.M04
import qualified Workflow.Api.M16

data RecServer05 = RecServer05
  { _recServer05Id :: Int
  , _recServer05Name :: Text
  , _recServer05Tags :: [Text]
  , _recServer05Totals :: Map.Map Text Int
  , _recServer05Parent :: Maybe Int
  }
  deriving (Eq, Show, Generic)

instance FromJSON RecServer05

instance ToJSON RecServer05

data RecServer05Event
  = RecServer05Created RecServer05
  | RecServer05Renamed Int Text
  | RecServer05Tagged Int [Text]
  | RecServer05Removed Int
  deriving (Eq, Show, Generic)

instance FromJSON RecServer05Event

instance ToJSON RecServer05Event

makeLenses ''RecServer05

defaultRecServer05 :: RecServer05
defaultRecServer05 =
  RecServer05
    { _recServer05Id = 5
    , _recServer05Name = "bench-salt-0"
    , _recServer05Tags = [Workflow.Server.M04.summaryServer04, Workflow.Api.M16.summaryApi16]
    , _recServer05Totals = Map.fromList [("weight", weightServer05)]
    , _recServer05Parent = Nothing
    }

applyRecServer05 :: RecServer05Event -> RecServer05 -> RecServer05
applyRecServer05 event value = case event of
  RecServer05Created new -> new
  RecServer05Renamed key name | key == _recServer05Id value -> value {_recServer05Name = Text.strip name}
  RecServer05Tagged key tags | key == _recServer05Id value -> value {_recServer05Tags = tags <> _recServer05Tags value}
  RecServer05Removed key | key == _recServer05Id value -> value {_recServer05Parent = Nothing}
  _ -> value

weightServer05 :: Int
weightServer05 = 5 + Workflow.Server.M04.weightServer04 + Workflow.Api.M16.weightApi16

summaryServer05 :: Text
summaryServer05 = Text.intercalate ":" [_recServer05Name defaultRecServer05, Text.pack (show weightServer05)]
