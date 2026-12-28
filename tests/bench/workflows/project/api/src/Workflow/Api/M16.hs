{-# LANGUAGE DataKinds #-}
{-# LANGUAGE DeriveGeneric #-}
{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE TypeOperators #-}

module Workflow.Api.M16 where

import Data.Aeson (FromJSON, ToJSON)
import qualified Data.Map.Strict as Map
import Data.Text (Text)
import qualified Data.Text as Text
import GHC.Generics (Generic)
import Servant.API
import qualified Workflow.Api.M04
import qualified Workflow.Api.M01
import qualified Workflow.Domain.M14

data RecApi16 = RecApi16
  { _recApi16Id :: Int
  , _recApi16Name :: Text
  , _recApi16Tags :: [Text]
  , _recApi16Totals :: Map.Map Text Int
  , _recApi16Parent :: Maybe Int
  }
  deriving (Eq, Show, Generic)

instance FromJSON RecApi16

instance ToJSON RecApi16

data RecApi16Event
  = RecApi16Created RecApi16
  | RecApi16Renamed Int Text
  | RecApi16Tagged Int [Text]
  | RecApi16Removed Int
  deriving (Eq, Show, Generic)

instance FromJSON RecApi16Event

instance ToJSON RecApi16Event

defaultRecApi16 :: RecApi16
defaultRecApi16 =
  RecApi16
    { _recApi16Id = 16
    , _recApi16Name = "bench-salt-0"
    , _recApi16Tags = [Workflow.Api.M04.summaryApi04, Workflow.Api.M01.summaryApi01, Workflow.Domain.M14.summaryDomain14]
    , _recApi16Totals = Map.fromList [("weight", weightApi16)]
    , _recApi16Parent = Nothing
    }

applyRecApi16 :: RecApi16Event -> RecApi16 -> RecApi16
applyRecApi16 event value = case event of
  RecApi16Created new -> new
  RecApi16Renamed key name | key == _recApi16Id value -> value {_recApi16Name = Text.strip name}
  RecApi16Tagged key tags | key == _recApi16Id value -> value {_recApi16Tags = tags <> _recApi16Tags value}
  RecApi16Removed key | key == _recApi16Id value -> value {_recApi16Parent = Nothing}
  _ -> value

weightApi16 :: Int
weightApi16 = 16 + Workflow.Api.M04.weightApi04 + Workflow.Api.M01.weightApi01 + Workflow.Domain.M14.weightDomain14

summaryApi16 :: Text
summaryApi16 = Text.intercalate ":" [_recApi16Name defaultRecApi16, Text.pack (show weightApi16)]

type RecApi16Api =
  "recApi16" :> Get '[JSON] [RecApi16]
    :<|> "recApi16" :> Capture "id" Int :> Get '[JSON] RecApi16
    :<|> "recApi16" :> ReqBody '[JSON] RecApi16Event :> Post '[JSON] RecApi16
