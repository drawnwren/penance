{-# LANGUAGE DeriveGeneric #-}
{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE TemplateHaskell #-}

module Workflow.Core.M30 where

import Control.Lens (makeLenses)
import Data.Aeson (FromJSON, ToJSON)
import qualified Data.Map.Strict as Map
import Data.Text (Text)
import qualified Data.Text as Text
import GHC.Generics (Generic)
import qualified Workflow.Core.M29

data RecCore30 = RecCore30
  { _recCore30Id :: Int
  , _recCore30Name :: Text
  , _recCore30Tags :: [Text]
  , _recCore30Totals :: Map.Map Text Int
  , _recCore30Parent :: Maybe Int
  }
  deriving (Eq, Show, Generic)

instance FromJSON RecCore30

instance ToJSON RecCore30

data RecCore30Event
  = RecCore30Created RecCore30
  | RecCore30Renamed Int Text
  | RecCore30Tagged Int [Text]
  | RecCore30Removed Int
  deriving (Eq, Show, Generic)

instance FromJSON RecCore30Event

instance ToJSON RecCore30Event

makeLenses ''RecCore30

defaultRecCore30 :: RecCore30
defaultRecCore30 =
  RecCore30
    { _recCore30Id = 30
    , _recCore30Name = "bench-salt-0"
    , _recCore30Tags = [Workflow.Core.M29.summaryCore29]
    , _recCore30Totals = Map.fromList [("weight", weightCore30)]
    , _recCore30Parent = Nothing
    }

applyRecCore30 :: RecCore30Event -> RecCore30 -> RecCore30
applyRecCore30 event value = case event of
  RecCore30Created new -> new
  RecCore30Renamed key name | key == _recCore30Id value -> value {_recCore30Name = Text.strip name}
  RecCore30Tagged key tags | key == _recCore30Id value -> value {_recCore30Tags = tags <> _recCore30Tags value}
  RecCore30Removed key | key == _recCore30Id value -> value {_recCore30Parent = Nothing}
  _ -> value

weightCore30 :: Int
weightCore30 = 30 + Workflow.Core.M29.weightCore29

summaryCore30 :: Text
summaryCore30 = Text.intercalate ":" [_recCore30Name defaultRecCore30, Text.pack (show weightCore30)]
