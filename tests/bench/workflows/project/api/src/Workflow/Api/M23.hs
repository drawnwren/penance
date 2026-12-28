{-# LANGUAGE DataKinds #-}
{-# LANGUAGE DeriveGeneric #-}
{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE TypeOperators #-}

module Workflow.Api.M23 where

import Data.Aeson (FromJSON, ToJSON)
import qualified Data.Map.Strict as Map
import Data.Text (Text)
import qualified Data.Text as Text
import GHC.Generics (Generic)
import Servant.API
import qualified Workflow.Api.M22
import qualified Workflow.Domain.M35

data RecApi23 = RecApi23
  { _recApi23Id :: Int
  , _recApi23Name :: Text
  , _recApi23Tags :: [Text]
  , _recApi23Totals :: Map.Map Text Int
  , _recApi23Parent :: Maybe Int
  }
  deriving (Eq, Show, Generic)

instance FromJSON RecApi23

instance ToJSON RecApi23

data RecApi23Event
  = RecApi23Created RecApi23
  | RecApi23Renamed Int Text
  | RecApi23Tagged Int [Text]
  | RecApi23Removed Int
  deriving (Eq, Show, Generic)

instance FromJSON RecApi23Event

instance ToJSON RecApi23Event

defaultRecApi23 :: RecApi23
defaultRecApi23 =
  RecApi23
    { _recApi23Id = 23
    , _recApi23Name = "bench-salt-0"
    , _recApi23Tags = [Workflow.Api.M22.summaryApi22, Workflow.Domain.M35.summaryDomain35]
    , _recApi23Totals = Map.fromList [("weight", weightApi23)]
    , _recApi23Parent = Nothing
    }

applyRecApi23 :: RecApi23Event -> RecApi23 -> RecApi23
applyRecApi23 event value = case event of
  RecApi23Created new -> new
  RecApi23Renamed key name | key == _recApi23Id value -> value {_recApi23Name = Text.strip name}
  RecApi23Tagged key tags | key == _recApi23Id value -> value {_recApi23Tags = tags <> _recApi23Tags value}
  RecApi23Removed key | key == _recApi23Id value -> value {_recApi23Parent = Nothing}
  _ -> value

weightApi23 :: Int
weightApi23 = 23 + Workflow.Api.M22.weightApi22 + Workflow.Domain.M35.weightDomain35

summaryApi23 :: Text
summaryApi23 = Text.intercalate ":" [_recApi23Name defaultRecApi23, Text.pack (show weightApi23)]

type RecApi23Api =
  "recApi23" :> Get '[JSON] [RecApi23]
    :<|> "recApi23" :> Capture "id" Int :> Get '[JSON] RecApi23
    :<|> "recApi23" :> ReqBody '[JSON] RecApi23Event :> Post '[JSON] RecApi23
