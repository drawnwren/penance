{-# LANGUAGE DeriveGeneric #-}
{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE TemplateHaskell #-}

module Workflow.Server.M20 where

import Control.Lens (makeLenses)
import Data.Aeson (FromJSON, ToJSON)
import qualified Data.Map.Strict as Map
import Data.Text (Text)
import qualified Data.Text as Text
import GHC.Generics (Generic)
import qualified Workflow.Server.M19
import qualified Workflow.Api.M11

data RecServer20 = RecServer20
  { _recServer20Id :: Int
  , _recServer20Name :: Text
  , _recServer20Tags :: [Text]
  , _recServer20Totals :: Map.Map Text Int
  , _recServer20Parent :: Maybe Int
  }
  deriving (Eq, Show, Generic)

instance FromJSON RecServer20

instance ToJSON RecServer20

data RecServer20Event
  = RecServer20Created RecServer20
  | RecServer20Renamed Int Text
  | RecServer20Tagged Int [Text]
  | RecServer20Removed Int
  deriving (Eq, Show, Generic)

instance FromJSON RecServer20Event

instance ToJSON RecServer20Event

makeLenses ''RecServer20

defaultRecServer20 :: RecServer20
defaultRecServer20 =
  RecServer20
    { _recServer20Id = 20
    , _recServer20Name = "bench-salt-0"
    , _recServer20Tags = [Workflow.Server.M19.summaryServer19, Workflow.Api.M11.summaryApi11]
    , _recServer20Totals = Map.fromList [("weight", weightServer20)]
    , _recServer20Parent = Nothing
    }

applyRecServer20 :: RecServer20Event -> RecServer20 -> RecServer20
applyRecServer20 event value = case event of
  RecServer20Created new -> new
  RecServer20Renamed key name | key == _recServer20Id value -> value {_recServer20Name = Text.strip name}
  RecServer20Tagged key tags | key == _recServer20Id value -> value {_recServer20Tags = tags <> _recServer20Tags value}
  RecServer20Removed key | key == _recServer20Id value -> value {_recServer20Parent = Nothing}
  _ -> value

weightServer20 :: Int
weightServer20 = 20 + Workflow.Server.M19.weightServer19 + Workflow.Api.M11.weightApi11

summaryServer20 :: Text
summaryServer20 = Text.intercalate ":" [_recServer20Name defaultRecServer20, Text.pack (show weightServer20)]
