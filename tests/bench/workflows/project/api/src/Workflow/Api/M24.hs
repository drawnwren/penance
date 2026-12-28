{-# LANGUAGE DataKinds #-}
{-# LANGUAGE DeriveGeneric #-}
{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE TypeOperators #-}

module Workflow.Api.M24 where

import Data.Aeson (FromJSON, ToJSON)
import qualified Data.Map.Strict as Map
import Data.Text (Text)
import qualified Data.Text as Text
import GHC.Generics (Generic)
import Servant.API
import qualified Workflow.Api.M23
import qualified Workflow.Domain.M03

data RecApi24 = RecApi24
  { _recApi24Id :: Int
  , _recApi24Name :: Text
  , _recApi24Tags :: [Text]
  , _recApi24Totals :: Map.Map Text Int
  , _recApi24Parent :: Maybe Int
  }
  deriving (Eq, Show, Generic)

instance FromJSON RecApi24

instance ToJSON RecApi24

data RecApi24Event
  = RecApi24Created RecApi24
  | RecApi24Renamed Int Text
  | RecApi24Tagged Int [Text]
  | RecApi24Removed Int
  deriving (Eq, Show, Generic)

instance FromJSON RecApi24Event

instance ToJSON RecApi24Event

defaultRecApi24 :: RecApi24
defaultRecApi24 =
  RecApi24
    { _recApi24Id = 24
    , _recApi24Name = "bench-salt-0"
    , _recApi24Tags = [Workflow.Api.M23.summaryApi23, Workflow.Domain.M03.summaryDomain03]
    , _recApi24Totals = Map.fromList [("weight", weightApi24)]
    , _recApi24Parent = Nothing
    }

applyRecApi24 :: RecApi24Event -> RecApi24 -> RecApi24
applyRecApi24 event value = case event of
  RecApi24Created new -> new
  RecApi24Renamed key name | key == _recApi24Id value -> value {_recApi24Name = Text.strip name}
  RecApi24Tagged key tags | key == _recApi24Id value -> value {_recApi24Tags = tags <> _recApi24Tags value}
  RecApi24Removed key | key == _recApi24Id value -> value {_recApi24Parent = Nothing}
  _ -> value

weightApi24 :: Int
weightApi24 = 24 + Workflow.Api.M23.weightApi23 + Workflow.Domain.M03.weightDomain03

summaryApi24 :: Text
summaryApi24 = Text.intercalate ":" [_recApi24Name defaultRecApi24, Text.pack (show weightApi24)]

type RecApi24Api =
  "recApi24" :> Get '[JSON] [RecApi24]
    :<|> "recApi24" :> Capture "id" Int :> Get '[JSON] RecApi24
    :<|> "recApi24" :> ReqBody '[JSON] RecApi24Event :> Post '[JSON] RecApi24
