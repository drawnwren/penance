{-# LANGUAGE DataKinds #-}
{-# LANGUAGE DeriveGeneric #-}
{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE TypeOperators #-}

module Workflow.Api.M19 where

import Data.Aeson (FromJSON, ToJSON)
import qualified Data.Map.Strict as Map
import Data.Text (Text)
import qualified Data.Text as Text
import GHC.Generics (Generic)
import Servant.API
import qualified Workflow.Api.M18
import qualified Workflow.Domain.M23

data RecApi19 = RecApi19
  { _recApi19Id :: Int
  , _recApi19Name :: Text
  , _recApi19Tags :: [Text]
  , _recApi19Totals :: Map.Map Text Int
  , _recApi19Parent :: Maybe Int
  }
  deriving (Eq, Show, Generic)

instance FromJSON RecApi19

instance ToJSON RecApi19

data RecApi19Event
  = RecApi19Created RecApi19
  | RecApi19Renamed Int Text
  | RecApi19Tagged Int [Text]
  | RecApi19Removed Int
  deriving (Eq, Show, Generic)

instance FromJSON RecApi19Event

instance ToJSON RecApi19Event

defaultRecApi19 :: RecApi19
defaultRecApi19 =
  RecApi19
    { _recApi19Id = 19
    , _recApi19Name = "bench-salt-0"
    , _recApi19Tags = [Workflow.Api.M18.summaryApi18, Workflow.Domain.M23.summaryDomain23]
    , _recApi19Totals = Map.fromList [("weight", weightApi19)]
    , _recApi19Parent = Nothing
    }

applyRecApi19 :: RecApi19Event -> RecApi19 -> RecApi19
applyRecApi19 event value = case event of
  RecApi19Created new -> new
  RecApi19Renamed key name | key == _recApi19Id value -> value {_recApi19Name = Text.strip name}
  RecApi19Tagged key tags | key == _recApi19Id value -> value {_recApi19Tags = tags <> _recApi19Tags value}
  RecApi19Removed key | key == _recApi19Id value -> value {_recApi19Parent = Nothing}
  _ -> value

weightApi19 :: Int
weightApi19 = 19 + Workflow.Api.M18.weightApi18 + Workflow.Domain.M23.weightDomain23

summaryApi19 :: Text
summaryApi19 = Text.intercalate ":" [_recApi19Name defaultRecApi19, Text.pack (show weightApi19)]

type RecApi19Api =
  "recApi19" :> Get '[JSON] [RecApi19]
    :<|> "recApi19" :> Capture "id" Int :> Get '[JSON] RecApi19
    :<|> "recApi19" :> ReqBody '[JSON] RecApi19Event :> Post '[JSON] RecApi19
