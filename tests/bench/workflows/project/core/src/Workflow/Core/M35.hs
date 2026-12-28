{-# LANGUAGE DeriveGeneric #-}
{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE TemplateHaskell #-}

module Workflow.Core.M35 where

import Control.Lens (makeLenses)
import Data.Aeson (FromJSON, ToJSON)
import qualified Data.Map.Strict as Map
import Data.Text (Text)
import qualified Data.Text as Text
import GHC.Generics (Generic)
import qualified Workflow.Core.M34

data RecCore35 = RecCore35
  { _recCore35Id :: Int
  , _recCore35Name :: Text
  , _recCore35Tags :: [Text]
  , _recCore35Totals :: Map.Map Text Int
  , _recCore35Parent :: Maybe Int
  }
  deriving (Eq, Show, Generic)

instance FromJSON RecCore35

instance ToJSON RecCore35

data RecCore35Event
  = RecCore35Created RecCore35
  | RecCore35Renamed Int Text
  | RecCore35Tagged Int [Text]
  | RecCore35Removed Int
  deriving (Eq, Show, Generic)

instance FromJSON RecCore35Event

instance ToJSON RecCore35Event

makeLenses ''RecCore35

defaultRecCore35 :: RecCore35
defaultRecCore35 =
  RecCore35
    { _recCore35Id = 35
    , _recCore35Name = "bench-salt-0"
    , _recCore35Tags = [Workflow.Core.M34.summaryCore34]
    , _recCore35Totals = Map.fromList [("weight", weightCore35)]
    , _recCore35Parent = Nothing
    }

applyRecCore35 :: RecCore35Event -> RecCore35 -> RecCore35
applyRecCore35 event value = case event of
  RecCore35Created new -> new
  RecCore35Renamed key name | key == _recCore35Id value -> value {_recCore35Name = Text.strip name}
  RecCore35Tagged key tags | key == _recCore35Id value -> value {_recCore35Tags = tags <> _recCore35Tags value}
  RecCore35Removed key | key == _recCore35Id value -> value {_recCore35Parent = Nothing}
  _ -> value

weightCore35 :: Int
weightCore35 = 35 + Workflow.Core.M34.weightCore34

summaryCore35 :: Text
summaryCore35 = Text.intercalate ":" [_recCore35Name defaultRecCore35, Text.pack (show weightCore35)]
