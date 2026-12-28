{-# LANGUAGE DeriveGeneric #-}
{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE TemplateHaskell #-}

module Workflow.Core.M40 where

import Control.Lens (makeLenses)
import Data.Aeson (FromJSON, ToJSON)
import qualified Data.Map.Strict as Map
import Data.Text (Text)
import qualified Data.Text as Text
import GHC.Generics (Generic)
import qualified Workflow.Core.M39

data RecCore40 = RecCore40
  { _recCore40Id :: Int
  , _recCore40Name :: Text
  , _recCore40Tags :: [Text]
  , _recCore40Totals :: Map.Map Text Int
  , _recCore40Parent :: Maybe Int
  }
  deriving (Eq, Show, Generic)

instance FromJSON RecCore40

instance ToJSON RecCore40

data RecCore40Event
  = RecCore40Created RecCore40
  | RecCore40Renamed Int Text
  | RecCore40Tagged Int [Text]
  | RecCore40Removed Int
  deriving (Eq, Show, Generic)

instance FromJSON RecCore40Event

instance ToJSON RecCore40Event

makeLenses ''RecCore40

defaultRecCore40 :: RecCore40
defaultRecCore40 =
  RecCore40
    { _recCore40Id = 40
    , _recCore40Name = "bench-salt-0"
    , _recCore40Tags = [Workflow.Core.M39.summaryCore39]
    , _recCore40Totals = Map.fromList [("weight", weightCore40)]
    , _recCore40Parent = Nothing
    }

applyRecCore40 :: RecCore40Event -> RecCore40 -> RecCore40
applyRecCore40 event value = case event of
  RecCore40Created new -> new
  RecCore40Renamed key name | key == _recCore40Id value -> value {_recCore40Name = Text.strip name}
  RecCore40Tagged key tags | key == _recCore40Id value -> value {_recCore40Tags = tags <> _recCore40Tags value}
  RecCore40Removed key | key == _recCore40Id value -> value {_recCore40Parent = Nothing}
  _ -> value

weightCore40 :: Int
weightCore40 = 40 + Workflow.Core.M39.weightCore39

summaryCore40 :: Text
summaryCore40 = Text.intercalate ":" [_recCore40Name defaultRecCore40, Text.pack (show weightCore40)]
