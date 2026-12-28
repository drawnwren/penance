{-# LANGUAGE DataKinds #-}
{-# LANGUAGE DeriveGeneric #-}
{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE TemplateHaskell #-}
{-# LANGUAGE TypeOperators #-}

module Workflow.Api.M15 where

import Control.Lens (makeLenses)
import Data.Aeson (FromJSON, ToJSON)
import qualified Data.Map.Strict as Map
import Data.Text (Text)
import qualified Data.Text as Text
import GHC.Generics (Generic)
import Servant.API
import qualified Workflow.Api.M14
import qualified Workflow.Domain.M11

data RecApi15 = RecApi15
  { _recApi15Id :: Int
  , _recApi15Name :: Text
  , _recApi15Tags :: [Text]
  , _recApi15Totals :: Map.Map Text Int
  , _recApi15Parent :: Maybe Int
  }
  deriving (Eq, Show, Generic)

instance FromJSON RecApi15

instance ToJSON RecApi15

data RecApi15Event
  = RecApi15Created RecApi15
  | RecApi15Renamed Int Text
  | RecApi15Tagged Int [Text]
  | RecApi15Removed Int
  deriving (Eq, Show, Generic)

instance FromJSON RecApi15Event

instance ToJSON RecApi15Event

makeLenses ''RecApi15

defaultRecApi15 :: RecApi15
defaultRecApi15 =
  RecApi15
    { _recApi15Id = 15
    , _recApi15Name = "bench-salt-0"
    , _recApi15Tags = [Workflow.Api.M14.summaryApi14, Workflow.Domain.M11.summaryDomain11]
    , _recApi15Totals = Map.fromList [("weight", weightApi15)]
    , _recApi15Parent = Nothing
    }

applyRecApi15 :: RecApi15Event -> RecApi15 -> RecApi15
applyRecApi15 event value = case event of
  RecApi15Created new -> new
  RecApi15Renamed key name | key == _recApi15Id value -> value {_recApi15Name = Text.strip name}
  RecApi15Tagged key tags | key == _recApi15Id value -> value {_recApi15Tags = tags <> _recApi15Tags value}
  RecApi15Removed key | key == _recApi15Id value -> value {_recApi15Parent = Nothing}
  _ -> value

weightApi15 :: Int
weightApi15 = 15 + Workflow.Api.M14.weightApi14 + Workflow.Domain.M11.weightDomain11

summaryApi15 :: Text
summaryApi15 = Text.intercalate ":" [_recApi15Name defaultRecApi15, Text.pack (show weightApi15)]

type RecApi15Api =
  "recApi15" :> Get '[JSON] [RecApi15]
    :<|> "recApi15" :> Capture "id" Int :> Get '[JSON] RecApi15
    :<|> "recApi15" :> ReqBody '[JSON] RecApi15Event :> Post '[JSON] RecApi15
