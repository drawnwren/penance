{-# LANGUAGE DataKinds #-}
{-# LANGUAGE DeriveGeneric #-}
{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE TypeOperators #-}

module Workflow.Api.M04 where

import Data.Aeson (FromJSON, ToJSON)
import qualified Data.Map.Strict as Map
import Data.Text (Text)
import qualified Data.Text as Text
import GHC.Generics (Generic)
import Servant.API
import qualified Workflow.Api.M03
import qualified Workflow.Domain.M13

data RecApi04 = RecApi04
  { _recApi04Id :: Int
  , _recApi04Name :: Text
  , _recApi04Tags :: [Text]
  , _recApi04Totals :: Map.Map Text Int
  , _recApi04Parent :: Maybe Int
  }
  deriving (Eq, Show, Generic)

instance FromJSON RecApi04

instance ToJSON RecApi04

data RecApi04Event
  = RecApi04Created RecApi04
  | RecApi04Renamed Int Text
  | RecApi04Tagged Int [Text]
  | RecApi04Removed Int
  deriving (Eq, Show, Generic)

instance FromJSON RecApi04Event

instance ToJSON RecApi04Event

defaultRecApi04 :: RecApi04
defaultRecApi04 =
  RecApi04
    { _recApi04Id = 4
    , _recApi04Name = "bench-salt-0"
    , _recApi04Tags = [Workflow.Api.M03.summaryApi03, Workflow.Domain.M13.summaryDomain13]
    , _recApi04Totals = Map.fromList [("weight", weightApi04)]
    , _recApi04Parent = Nothing
    }

applyRecApi04 :: RecApi04Event -> RecApi04 -> RecApi04
applyRecApi04 event value = case event of
  RecApi04Created new -> new
  RecApi04Renamed key name | key == _recApi04Id value -> value {_recApi04Name = Text.strip name}
  RecApi04Tagged key tags | key == _recApi04Id value -> value {_recApi04Tags = tags <> _recApi04Tags value}
  RecApi04Removed key | key == _recApi04Id value -> value {_recApi04Parent = Nothing}
  _ -> value

weightApi04 :: Int
weightApi04 = 4 + Workflow.Api.M03.weightApi03 + Workflow.Domain.M13.weightDomain13

summaryApi04 :: Text
summaryApi04 = Text.intercalate ":" [_recApi04Name defaultRecApi04, Text.pack (show weightApi04)]

type RecApi04Api =
  "recApi04" :> Get '[JSON] [RecApi04]
    :<|> "recApi04" :> Capture "id" Int :> Get '[JSON] RecApi04
    :<|> "recApi04" :> ReqBody '[JSON] RecApi04Event :> Post '[JSON] RecApi04
