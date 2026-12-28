{-# LANGUAGE DataKinds #-}
{-# LANGUAGE DeriveGeneric #-}
{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE TypeOperators #-}

module Workflow.Api.M09 where

import Data.Aeson (FromJSON, ToJSON)
import qualified Data.Map.Strict as Map
import Data.Text (Text)
import qualified Data.Text as Text
import GHC.Generics (Generic)
import Servant.API
import qualified Workflow.Api.M08
import qualified Workflow.Domain.M28

data RecApi09 = RecApi09
  { _recApi09Id :: Int
  , _recApi09Name :: Text
  , _recApi09Tags :: [Text]
  , _recApi09Totals :: Map.Map Text Int
  , _recApi09Parent :: Maybe Int
  }
  deriving (Eq, Show, Generic)

instance FromJSON RecApi09

instance ToJSON RecApi09

data RecApi09Event
  = RecApi09Created RecApi09
  | RecApi09Renamed Int Text
  | RecApi09Tagged Int [Text]
  | RecApi09Removed Int
  deriving (Eq, Show, Generic)

instance FromJSON RecApi09Event

instance ToJSON RecApi09Event

defaultRecApi09 :: RecApi09
defaultRecApi09 =
  RecApi09
    { _recApi09Id = 9
    , _recApi09Name = "bench-salt-0"
    , _recApi09Tags = [Workflow.Api.M08.summaryApi08, Workflow.Domain.M28.summaryDomain28]
    , _recApi09Totals = Map.fromList [("weight", weightApi09)]
    , _recApi09Parent = Nothing
    }

applyRecApi09 :: RecApi09Event -> RecApi09 -> RecApi09
applyRecApi09 event value = case event of
  RecApi09Created new -> new
  RecApi09Renamed key name | key == _recApi09Id value -> value {_recApi09Name = Text.strip name}
  RecApi09Tagged key tags | key == _recApi09Id value -> value {_recApi09Tags = tags <> _recApi09Tags value}
  RecApi09Removed key | key == _recApi09Id value -> value {_recApi09Parent = Nothing}
  _ -> value

weightApi09 :: Int
weightApi09 = 9 + Workflow.Api.M08.weightApi08 + Workflow.Domain.M28.weightDomain28

summaryApi09 :: Text
summaryApi09 = Text.intercalate ":" [_recApi09Name defaultRecApi09, Text.pack (show weightApi09)]

type RecApi09Api =
  "recApi09" :> Get '[JSON] [RecApi09]
    :<|> "recApi09" :> Capture "id" Int :> Get '[JSON] RecApi09
    :<|> "recApi09" :> ReqBody '[JSON] RecApi09Event :> Post '[JSON] RecApi09
