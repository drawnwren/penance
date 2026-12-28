{-# LANGUAGE DataKinds #-}
{-# LANGUAGE DeriveGeneric #-}
{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE TypeOperators #-}

module Workflow.Api.M22 where

import Data.Aeson (FromJSON, ToJSON)
import qualified Data.Map.Strict as Map
import Data.Text (Text)
import qualified Data.Text as Text
import GHC.Generics (Generic)
import Servant.API
import qualified Workflow.Api.M21
import qualified Workflow.Domain.M32

data RecApi22 = RecApi22
  { _recApi22Id :: Int
  , _recApi22Name :: Text
  , _recApi22Tags :: [Text]
  , _recApi22Totals :: Map.Map Text Int
  , _recApi22Parent :: Maybe Int
  }
  deriving (Eq, Show, Generic)

instance FromJSON RecApi22

instance ToJSON RecApi22

data RecApi22Event
  = RecApi22Created RecApi22
  | RecApi22Renamed Int Text
  | RecApi22Tagged Int [Text]
  | RecApi22Removed Int
  deriving (Eq, Show, Generic)

instance FromJSON RecApi22Event

instance ToJSON RecApi22Event

defaultRecApi22 :: RecApi22
defaultRecApi22 =
  RecApi22
    { _recApi22Id = 22
    , _recApi22Name = "bench-salt-0"
    , _recApi22Tags = [Workflow.Api.M21.summaryApi21, Workflow.Domain.M32.summaryDomain32]
    , _recApi22Totals = Map.fromList [("weight", weightApi22)]
    , _recApi22Parent = Nothing
    }

applyRecApi22 :: RecApi22Event -> RecApi22 -> RecApi22
applyRecApi22 event value = case event of
  RecApi22Created new -> new
  RecApi22Renamed key name | key == _recApi22Id value -> value {_recApi22Name = Text.strip name}
  RecApi22Tagged key tags | key == _recApi22Id value -> value {_recApi22Tags = tags <> _recApi22Tags value}
  RecApi22Removed key | key == _recApi22Id value -> value {_recApi22Parent = Nothing}
  _ -> value

weightApi22 :: Int
weightApi22 = 22 + Workflow.Api.M21.weightApi21 + Workflow.Domain.M32.weightDomain32

summaryApi22 :: Text
summaryApi22 = Text.intercalate ":" [_recApi22Name defaultRecApi22, Text.pack (show weightApi22)]

type RecApi22Api =
  "recApi22" :> Get '[JSON] [RecApi22]
    :<|> "recApi22" :> Capture "id" Int :> Get '[JSON] RecApi22
    :<|> "recApi22" :> ReqBody '[JSON] RecApi22Event :> Post '[JSON] RecApi22
