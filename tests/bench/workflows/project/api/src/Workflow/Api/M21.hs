{-# LANGUAGE DataKinds #-}
{-# LANGUAGE DeriveGeneric #-}
{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE TypeOperators #-}

module Workflow.Api.M21 where

import Data.Aeson (FromJSON, ToJSON)
import qualified Data.Map.Strict as Map
import Data.Text (Text)
import qualified Data.Text as Text
import GHC.Generics (Generic)
import Servant.API
import qualified Workflow.Api.M05
import qualified Workflow.Api.M01
import qualified Workflow.Domain.M29

data RecApi21 = RecApi21
  { _recApi21Id :: Int
  , _recApi21Name :: Text
  , _recApi21Tags :: [Text]
  , _recApi21Totals :: Map.Map Text Int
  , _recApi21Parent :: Maybe Int
  }
  deriving (Eq, Show, Generic)

instance FromJSON RecApi21

instance ToJSON RecApi21

data RecApi21Event
  = RecApi21Created RecApi21
  | RecApi21Renamed Int Text
  | RecApi21Tagged Int [Text]
  | RecApi21Removed Int
  deriving (Eq, Show, Generic)

instance FromJSON RecApi21Event

instance ToJSON RecApi21Event

defaultRecApi21 :: RecApi21
defaultRecApi21 =
  RecApi21
    { _recApi21Id = 21
    , _recApi21Name = "bench-salt-0"
    , _recApi21Tags = [Workflow.Api.M05.summaryApi05, Workflow.Api.M01.summaryApi01, Workflow.Domain.M29.summaryDomain29]
    , _recApi21Totals = Map.fromList [("weight", weightApi21)]
    , _recApi21Parent = Nothing
    }

applyRecApi21 :: RecApi21Event -> RecApi21 -> RecApi21
applyRecApi21 event value = case event of
  RecApi21Created new -> new
  RecApi21Renamed key name | key == _recApi21Id value -> value {_recApi21Name = Text.strip name}
  RecApi21Tagged key tags | key == _recApi21Id value -> value {_recApi21Tags = tags <> _recApi21Tags value}
  RecApi21Removed key | key == _recApi21Id value -> value {_recApi21Parent = Nothing}
  _ -> value

weightApi21 :: Int
weightApi21 = 21 + Workflow.Api.M05.weightApi05 + Workflow.Api.M01.weightApi01 + Workflow.Domain.M29.weightDomain29

summaryApi21 :: Text
summaryApi21 = Text.intercalate ":" [_recApi21Name defaultRecApi21, Text.pack (show weightApi21)]

type RecApi21Api =
  "recApi21" :> Get '[JSON] [RecApi21]
    :<|> "recApi21" :> Capture "id" Int :> Get '[JSON] RecApi21
    :<|> "recApi21" :> ReqBody '[JSON] RecApi21Event :> Post '[JSON] RecApi21
