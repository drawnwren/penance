{-# LANGUAGE DeriveGeneric #-}
{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE TemplateHaskell #-}

module Workflow.Domain.M30 where

import Control.Lens (makeLenses)
import Data.Aeson (FromJSON, ToJSON)
import qualified Data.Map.Strict as Map
import Data.Text (Text)
import qualified Data.Text as Text
import GHC.Generics (Generic)
import qualified Workflow.Domain.M29
import qualified Workflow.Core.M11

data RecDomain30 = RecDomain30
  { _recDomain30Id :: Int
  , _recDomain30Name :: Text
  , _recDomain30Tags :: [Text]
  , _recDomain30Totals :: Map.Map Text Int
  , _recDomain30Parent :: Maybe Int
  }
  deriving (Eq, Show, Generic)

instance FromJSON RecDomain30

instance ToJSON RecDomain30

data RecDomain30Event
  = RecDomain30Created RecDomain30
  | RecDomain30Renamed Int Text
  | RecDomain30Tagged Int [Text]
  | RecDomain30Removed Int
  deriving (Eq, Show, Generic)

instance FromJSON RecDomain30Event

instance ToJSON RecDomain30Event

makeLenses ''RecDomain30

defaultRecDomain30 :: RecDomain30
defaultRecDomain30 =
  RecDomain30
    { _recDomain30Id = 30
    , _recDomain30Name = "bench-salt-0"
    , _recDomain30Tags = [Workflow.Domain.M29.summaryDomain29, Workflow.Core.M11.summaryCore11]
    , _recDomain30Totals = Map.fromList [("weight", weightDomain30)]
    , _recDomain30Parent = Nothing
    }

applyRecDomain30 :: RecDomain30Event -> RecDomain30 -> RecDomain30
applyRecDomain30 event value = case event of
  RecDomain30Created new -> new
  RecDomain30Renamed key name | key == _recDomain30Id value -> value {_recDomain30Name = Text.strip name}
  RecDomain30Tagged key tags | key == _recDomain30Id value -> value {_recDomain30Tags = tags <> _recDomain30Tags value}
  RecDomain30Removed key | key == _recDomain30Id value -> value {_recDomain30Parent = Nothing}
  _ -> value

weightDomain30 :: Int
weightDomain30 = 30 + Workflow.Domain.M29.weightDomain29 + Workflow.Core.M11.weightCore11

summaryDomain30 :: Text
summaryDomain30 = Text.intercalate ":" [_recDomain30Name defaultRecDomain30, Text.pack (show weightDomain30)]
