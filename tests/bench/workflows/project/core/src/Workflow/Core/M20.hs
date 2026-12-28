{-# LANGUAGE DeriveGeneric #-}
{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE TemplateHaskell #-}

module Workflow.Core.M20 where

import Control.Lens (makeLenses)
import Data.Aeson (FromJSON, ToJSON)
import qualified Data.Map.Strict as Map
import Data.Text (Text)
import qualified Data.Text as Text
import GHC.Generics (Generic)
import qualified Workflow.Core.M19

data RecCore20 = RecCore20
  { _recCore20Id :: Int
  , _recCore20Name :: Text
  , _recCore20Tags :: [Text]
  , _recCore20Totals :: Map.Map Text Int
  , _recCore20Parent :: Maybe Int
  }
  deriving (Eq, Show, Generic)

instance FromJSON RecCore20

instance ToJSON RecCore20

data RecCore20Event
  = RecCore20Created RecCore20
  | RecCore20Renamed Int Text
  | RecCore20Tagged Int [Text]
  | RecCore20Removed Int
  deriving (Eq, Show, Generic)

instance FromJSON RecCore20Event

instance ToJSON RecCore20Event

makeLenses ''RecCore20

defaultRecCore20 :: RecCore20
defaultRecCore20 =
  RecCore20
    { _recCore20Id = 20
    , _recCore20Name = "bench-salt-0"
    , _recCore20Tags = [Workflow.Core.M19.summaryCore19]
    , _recCore20Totals = Map.fromList [("weight", weightCore20)]
    , _recCore20Parent = Nothing
    }

applyRecCore20 :: RecCore20Event -> RecCore20 -> RecCore20
applyRecCore20 event value = case event of
  RecCore20Created new -> new
  RecCore20Renamed key name | key == _recCore20Id value -> value {_recCore20Name = Text.strip name}
  RecCore20Tagged key tags | key == _recCore20Id value -> value {_recCore20Tags = tags <> _recCore20Tags value}
  RecCore20Removed key | key == _recCore20Id value -> value {_recCore20Parent = Nothing}
  _ -> value

weightCore20 :: Int
weightCore20 = 20 + Workflow.Core.M19.weightCore19

summaryCore20 :: Text
summaryCore20 = Text.intercalate ":" [_recCore20Name defaultRecCore20, Text.pack (show weightCore20)]
