{-# LANGUAGE DeriveGeneric #-}
{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE TemplateHaskell #-}

module Workflow.Core.M10 where

import Control.Lens (makeLenses)
import Data.Aeson (FromJSON, ToJSON)
import qualified Data.Map.Strict as Map
import Data.Text (Text)
import qualified Data.Text as Text
import GHC.Generics (Generic)
import qualified Workflow.Core.M09

data RecCore10 = RecCore10
  { _recCore10Id :: Int
  , _recCore10Name :: Text
  , _recCore10Tags :: [Text]
  , _recCore10Totals :: Map.Map Text Int
  , _recCore10Parent :: Maybe Int
  }
  deriving (Eq, Show, Generic)

instance FromJSON RecCore10

instance ToJSON RecCore10

data RecCore10Event
  = RecCore10Created RecCore10
  | RecCore10Renamed Int Text
  | RecCore10Tagged Int [Text]
  | RecCore10Removed Int
  deriving (Eq, Show, Generic)

instance FromJSON RecCore10Event

instance ToJSON RecCore10Event

makeLenses ''RecCore10

defaultRecCore10 :: RecCore10
defaultRecCore10 =
  RecCore10
    { _recCore10Id = 10
    , _recCore10Name = "bench-salt-0"
    , _recCore10Tags = [Workflow.Core.M09.summaryCore09]
    , _recCore10Totals = Map.fromList [("weight", weightCore10)]
    , _recCore10Parent = Nothing
    }

applyRecCore10 :: RecCore10Event -> RecCore10 -> RecCore10
applyRecCore10 event value = case event of
  RecCore10Created new -> new
  RecCore10Renamed key name | key == _recCore10Id value -> value {_recCore10Name = Text.strip name}
  RecCore10Tagged key tags | key == _recCore10Id value -> value {_recCore10Tags = tags <> _recCore10Tags value}
  RecCore10Removed key | key == _recCore10Id value -> value {_recCore10Parent = Nothing}
  _ -> value

weightCore10 :: Int
weightCore10 = 10 + Workflow.Core.M09.weightCore09

summaryCore10 :: Text
summaryCore10 = Text.intercalate ":" [_recCore10Name defaultRecCore10, Text.pack (show weightCore10)]
