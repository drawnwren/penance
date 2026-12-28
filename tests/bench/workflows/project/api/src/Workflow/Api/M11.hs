{-# LANGUAGE DataKinds #-}
{-# LANGUAGE DeriveGeneric #-}
{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE TypeOperators #-}

module Workflow.Api.M11 where

import Data.Aeson (FromJSON, ToJSON)
import qualified Data.Map.Strict as Map
import Data.Text (Text)
import qualified Data.Text as Text
import GHC.Generics (Generic)
import Servant.API
import qualified Workflow.Api.M03
import qualified Workflow.Api.M01
import qualified Workflow.Domain.M34

data RecApi11 = RecApi11
  { _recApi11Id :: Int
  , _recApi11Name :: Text
  , _recApi11Tags :: [Text]
  , _recApi11Totals :: Map.Map Text Int
  , _recApi11Parent :: Maybe Int
  }
  deriving (Eq, Show, Generic)

instance FromJSON RecApi11

instance ToJSON RecApi11

data RecApi11Event
  = RecApi11Created RecApi11
  | RecApi11Renamed Int Text
  | RecApi11Tagged Int [Text]
  | RecApi11Removed Int
  deriving (Eq, Show, Generic)

instance FromJSON RecApi11Event

instance ToJSON RecApi11Event

defaultRecApi11 :: RecApi11
defaultRecApi11 =
  RecApi11
    { _recApi11Id = 11
    , _recApi11Name = "bench-salt-0"
    , _recApi11Tags = [Workflow.Api.M03.summaryApi03, Workflow.Api.M01.summaryApi01, Workflow.Domain.M34.summaryDomain34]
    , _recApi11Totals = Map.fromList [("weight", weightApi11)]
    , _recApi11Parent = Nothing
    }

applyRecApi11 :: RecApi11Event -> RecApi11 -> RecApi11
applyRecApi11 event value = case event of
  RecApi11Created new -> new
  RecApi11Renamed key name | key == _recApi11Id value -> value {_recApi11Name = Text.strip name}
  RecApi11Tagged key tags | key == _recApi11Id value -> value {_recApi11Tags = tags <> _recApi11Tags value}
  RecApi11Removed key | key == _recApi11Id value -> value {_recApi11Parent = Nothing}
  _ -> value

weightApi11 :: Int
weightApi11 = 11 + Workflow.Api.M03.weightApi03 + Workflow.Api.M01.weightApi01 + Workflow.Domain.M34.weightDomain34

summaryApi11 :: Text
summaryApi11 = Text.intercalate ":" [_recApi11Name defaultRecApi11, Text.pack (show weightApi11)]

type RecApi11Api =
  "recApi11" :> Get '[JSON] [RecApi11]
    :<|> "recApi11" :> Capture "id" Int :> Get '[JSON] RecApi11
    :<|> "recApi11" :> ReqBody '[JSON] RecApi11Event :> Post '[JSON] RecApi11
