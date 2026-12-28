{-# LANGUAGE DataKinds #-}
{-# LANGUAGE DeriveGeneric #-}
{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE TypeOperators #-}

module Workflow.Api.M08 where

import Data.Aeson (FromJSON, ToJSON)
import qualified Data.Map.Strict as Map
import Data.Text (Text)
import qualified Data.Text as Text
import GHC.Generics (Generic)
import Servant.API
import qualified Workflow.Api.M07
import qualified Workflow.Domain.M25

data RecApi08 = RecApi08
  { _recApi08Id :: Int
  , _recApi08Name :: Text
  , _recApi08Tags :: [Text]
  , _recApi08Totals :: Map.Map Text Int
  , _recApi08Parent :: Maybe Int
  }
  deriving (Eq, Show, Generic)

instance FromJSON RecApi08

instance ToJSON RecApi08

data RecApi08Event
  = RecApi08Created RecApi08
  | RecApi08Renamed Int Text
  | RecApi08Tagged Int [Text]
  | RecApi08Removed Int
  deriving (Eq, Show, Generic)

instance FromJSON RecApi08Event

instance ToJSON RecApi08Event

defaultRecApi08 :: RecApi08
defaultRecApi08 =
  RecApi08
    { _recApi08Id = 8
    , _recApi08Name = "bench-salt-0"
    , _recApi08Tags = [Workflow.Api.M07.summaryApi07, Workflow.Domain.M25.summaryDomain25]
    , _recApi08Totals = Map.fromList [("weight", weightApi08)]
    , _recApi08Parent = Nothing
    }

applyRecApi08 :: RecApi08Event -> RecApi08 -> RecApi08
applyRecApi08 event value = case event of
  RecApi08Created new -> new
  RecApi08Renamed key name | key == _recApi08Id value -> value {_recApi08Name = Text.strip name}
  RecApi08Tagged key tags | key == _recApi08Id value -> value {_recApi08Tags = tags <> _recApi08Tags value}
  RecApi08Removed key | key == _recApi08Id value -> value {_recApi08Parent = Nothing}
  _ -> value

weightApi08 :: Int
weightApi08 = 8 + Workflow.Api.M07.weightApi07 + Workflow.Domain.M25.weightDomain25

summaryApi08 :: Text
summaryApi08 = Text.intercalate ":" [_recApi08Name defaultRecApi08, Text.pack (show weightApi08)]

type RecApi08Api =
  "recApi08" :> Get '[JSON] [RecApi08]
    :<|> "recApi08" :> Capture "id" Int :> Get '[JSON] RecApi08
    :<|> "recApi08" :> ReqBody '[JSON] RecApi08Event :> Post '[JSON] RecApi08
