{-# LANGUAGE DataKinds #-}
{-# LANGUAGE DeriveGeneric #-}
{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE TypeOperators #-}

module Workflow.Api.M17 where

import Data.Aeson (FromJSON, ToJSON)
import qualified Data.Map.Strict as Map
import Data.Text (Text)
import qualified Data.Text as Text
import GHC.Generics (Generic)
import Servant.API
import qualified Workflow.Api.M16
import qualified Workflow.Domain.M17

data RecApi17 = RecApi17
  { _recApi17Id :: Int
  , _recApi17Name :: Text
  , _recApi17Tags :: [Text]
  , _recApi17Totals :: Map.Map Text Int
  , _recApi17Parent :: Maybe Int
  }
  deriving (Eq, Show, Generic)

instance FromJSON RecApi17

instance ToJSON RecApi17

data RecApi17Event
  = RecApi17Created RecApi17
  | RecApi17Renamed Int Text
  | RecApi17Tagged Int [Text]
  | RecApi17Removed Int
  deriving (Eq, Show, Generic)

instance FromJSON RecApi17Event

instance ToJSON RecApi17Event

defaultRecApi17 :: RecApi17
defaultRecApi17 =
  RecApi17
    { _recApi17Id = 17
    , _recApi17Name = "bench-salt-0"
    , _recApi17Tags = [Workflow.Api.M16.summaryApi16, Workflow.Domain.M17.summaryDomain17]
    , _recApi17Totals = Map.fromList [("weight", weightApi17)]
    , _recApi17Parent = Nothing
    }

applyRecApi17 :: RecApi17Event -> RecApi17 -> RecApi17
applyRecApi17 event value = case event of
  RecApi17Created new -> new
  RecApi17Renamed key name | key == _recApi17Id value -> value {_recApi17Name = Text.strip name}
  RecApi17Tagged key tags | key == _recApi17Id value -> value {_recApi17Tags = tags <> _recApi17Tags value}
  RecApi17Removed key | key == _recApi17Id value -> value {_recApi17Parent = Nothing}
  _ -> value

weightApi17 :: Int
weightApi17 = 17 + Workflow.Api.M16.weightApi16 + Workflow.Domain.M17.weightDomain17

summaryApi17 :: Text
summaryApi17 = Text.intercalate ":" [_recApi17Name defaultRecApi17, Text.pack (show weightApi17)]

type RecApi17Api =
  "recApi17" :> Get '[JSON] [RecApi17]
    :<|> "recApi17" :> Capture "id" Int :> Get '[JSON] RecApi17
    :<|> "recApi17" :> ReqBody '[JSON] RecApi17Event :> Post '[JSON] RecApi17
