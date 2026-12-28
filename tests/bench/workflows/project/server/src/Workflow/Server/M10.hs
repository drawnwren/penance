{-# LANGUAGE DeriveGeneric #-}
{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE TemplateHaskell #-}

module Workflow.Server.M10 where

import Control.Lens (makeLenses)
import Data.Aeson (FromJSON, ToJSON)
import qualified Data.Map.Strict as Map
import Data.Text (Text)
import qualified Data.Text as Text
import GHC.Generics (Generic)
import qualified Workflow.Server.M09
import qualified Workflow.Api.M06

data RecServer10 = RecServer10
  { _recServer10Id :: Int
  , _recServer10Name :: Text
  , _recServer10Tags :: [Text]
  , _recServer10Totals :: Map.Map Text Int
  , _recServer10Parent :: Maybe Int
  }
  deriving (Eq, Show, Generic)

instance FromJSON RecServer10

instance ToJSON RecServer10

data RecServer10Event
  = RecServer10Created RecServer10
  | RecServer10Renamed Int Text
  | RecServer10Tagged Int [Text]
  | RecServer10Removed Int
  deriving (Eq, Show, Generic)

instance FromJSON RecServer10Event

instance ToJSON RecServer10Event

makeLenses ''RecServer10

defaultRecServer10 :: RecServer10
defaultRecServer10 =
  RecServer10
    { _recServer10Id = 10
    , _recServer10Name = "bench-salt-0"
    , _recServer10Tags = [Workflow.Server.M09.summaryServer09, Workflow.Api.M06.summaryApi06]
    , _recServer10Totals = Map.fromList [("weight", weightServer10)]
    , _recServer10Parent = Nothing
    }

applyRecServer10 :: RecServer10Event -> RecServer10 -> RecServer10
applyRecServer10 event value = case event of
  RecServer10Created new -> new
  RecServer10Renamed key name | key == _recServer10Id value -> value {_recServer10Name = Text.strip name}
  RecServer10Tagged key tags | key == _recServer10Id value -> value {_recServer10Tags = tags <> _recServer10Tags value}
  RecServer10Removed key | key == _recServer10Id value -> value {_recServer10Parent = Nothing}
  _ -> value

weightServer10 :: Int
weightServer10 = 10 + Workflow.Server.M09.weightServer09 + Workflow.Api.M06.weightApi06

summaryServer10 :: Text
summaryServer10 = Text.intercalate ":" [_recServer10Name defaultRecServer10, Text.pack (show weightServer10)]
