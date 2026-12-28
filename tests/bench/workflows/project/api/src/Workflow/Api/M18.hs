{-# LANGUAGE DataKinds #-}
{-# LANGUAGE DeriveGeneric #-}
{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE TypeOperators #-}

module Workflow.Api.M18 where

import Data.Aeson (FromJSON, ToJSON)
import qualified Data.Map.Strict as Map
import Data.Text (Text)
import qualified Data.Text as Text
import GHC.Generics (Generic)
import Servant.API
import qualified Workflow.Api.M17
import qualified Workflow.Domain.M20

data RecApi18 = RecApi18
  { _recApi18Id :: Int
  , _recApi18Name :: Text
  , _recApi18Tags :: [Text]
  , _recApi18Totals :: Map.Map Text Int
  , _recApi18Parent :: Maybe Int
  }
  deriving (Eq, Show, Generic)

instance FromJSON RecApi18

instance ToJSON RecApi18

data RecApi18Event
  = RecApi18Created RecApi18
  | RecApi18Renamed Int Text
  | RecApi18Tagged Int [Text]
  | RecApi18Removed Int
  deriving (Eq, Show, Generic)

instance FromJSON RecApi18Event

instance ToJSON RecApi18Event

defaultRecApi18 :: RecApi18
defaultRecApi18 =
  RecApi18
    { _recApi18Id = 18
    , _recApi18Name = "bench-salt-0"
    , _recApi18Tags = [Workflow.Api.M17.summaryApi17, Workflow.Domain.M20.summaryDomain20]
    , _recApi18Totals = Map.fromList [("weight", weightApi18)]
    , _recApi18Parent = Nothing
    }

applyRecApi18 :: RecApi18Event -> RecApi18 -> RecApi18
applyRecApi18 event value = case event of
  RecApi18Created new -> new
  RecApi18Renamed key name | key == _recApi18Id value -> value {_recApi18Name = Text.strip name}
  RecApi18Tagged key tags | key == _recApi18Id value -> value {_recApi18Tags = tags <> _recApi18Tags value}
  RecApi18Removed key | key == _recApi18Id value -> value {_recApi18Parent = Nothing}
  _ -> value

weightApi18 :: Int
weightApi18 = 18 + Workflow.Api.M17.weightApi17 + Workflow.Domain.M20.weightDomain20

summaryApi18 :: Text
summaryApi18 = Text.intercalate ":" [_recApi18Name defaultRecApi18, Text.pack (show weightApi18)]

type RecApi18Api =
  "recApi18" :> Get '[JSON] [RecApi18]
    :<|> "recApi18" :> Capture "id" Int :> Get '[JSON] RecApi18
    :<|> "recApi18" :> ReqBody '[JSON] RecApi18Event :> Post '[JSON] RecApi18
