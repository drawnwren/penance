{-# LANGUAGE DataKinds #-}
{-# LANGUAGE DeriveGeneric #-}
{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE TypeOperators #-}

module Workflow.Api.M01 where

import Data.Aeson (FromJSON, ToJSON)
import qualified Data.Map.Strict as Map
import Data.Text (Text)
import qualified Data.Text as Text
import GHC.Generics (Generic)
import Servant.API
import qualified Workflow.Domain.M04

data RecApi01 = RecApi01
  { _recApi01Id :: Int
  , _recApi01Name :: Text
  , _recApi01Tags :: [Text]
  , _recApi01Totals :: Map.Map Text Int
  , _recApi01Parent :: Maybe Int
  }
  deriving (Eq, Show, Generic)

instance FromJSON RecApi01

instance ToJSON RecApi01

data RecApi01Event
  = RecApi01Created RecApi01
  | RecApi01Renamed Int Text
  | RecApi01Tagged Int [Text]
  | RecApi01Removed Int
  deriving (Eq, Show, Generic)

instance FromJSON RecApi01Event

instance ToJSON RecApi01Event

defaultRecApi01 :: RecApi01
defaultRecApi01 =
  RecApi01
    { _recApi01Id = 1
    , _recApi01Name = "bench-salt-0"
    , _recApi01Tags = [Workflow.Domain.M04.summaryDomain04]
    , _recApi01Totals = Map.fromList [("weight", weightApi01)]
    , _recApi01Parent = Nothing
    }

applyRecApi01 :: RecApi01Event -> RecApi01 -> RecApi01
applyRecApi01 event value = case event of
  RecApi01Created new -> new
  RecApi01Renamed key name | key == _recApi01Id value -> value {_recApi01Name = Text.strip name}
  RecApi01Tagged key tags | key == _recApi01Id value -> value {_recApi01Tags = tags <> _recApi01Tags value}
  RecApi01Removed key | key == _recApi01Id value -> value {_recApi01Parent = Nothing}
  _ -> value

weightApi01 :: Int
weightApi01 = 1 + Workflow.Domain.M04.weightDomain04

summaryApi01 :: Text
summaryApi01 = Text.intercalate ":" [_recApi01Name defaultRecApi01, Text.pack (show weightApi01)]

type RecApi01Api =
  "recApi01" :> Get '[JSON] [RecApi01]
    :<|> "recApi01" :> Capture "id" Int :> Get '[JSON] RecApi01
    :<|> "recApi01" :> ReqBody '[JSON] RecApi01Event :> Post '[JSON] RecApi01
