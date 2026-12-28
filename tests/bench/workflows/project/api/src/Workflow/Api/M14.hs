{-# LANGUAGE DataKinds #-}
{-# LANGUAGE DeriveGeneric #-}
{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE TypeOperators #-}

module Workflow.Api.M14 where

import Data.Aeson (FromJSON, ToJSON)
import qualified Data.Map.Strict as Map
import Data.Text (Text)
import qualified Data.Text as Text
import GHC.Generics (Generic)
import Servant.API
import qualified Workflow.Api.M13
import qualified Workflow.Domain.M08

data RecApi14 = RecApi14
  { _recApi14Id :: Int
  , _recApi14Name :: Text
  , _recApi14Tags :: [Text]
  , _recApi14Totals :: Map.Map Text Int
  , _recApi14Parent :: Maybe Int
  }
  deriving (Eq, Show, Generic)

instance FromJSON RecApi14

instance ToJSON RecApi14

data RecApi14Event
  = RecApi14Created RecApi14
  | RecApi14Renamed Int Text
  | RecApi14Tagged Int [Text]
  | RecApi14Removed Int
  deriving (Eq, Show, Generic)

instance FromJSON RecApi14Event

instance ToJSON RecApi14Event

defaultRecApi14 :: RecApi14
defaultRecApi14 =
  RecApi14
    { _recApi14Id = 14
    , _recApi14Name = "bench-salt-0"
    , _recApi14Tags = [Workflow.Api.M13.summaryApi13, Workflow.Domain.M08.summaryDomain08]
    , _recApi14Totals = Map.fromList [("weight", weightApi14)]
    , _recApi14Parent = Nothing
    }

applyRecApi14 :: RecApi14Event -> RecApi14 -> RecApi14
applyRecApi14 event value = case event of
  RecApi14Created new -> new
  RecApi14Renamed key name | key == _recApi14Id value -> value {_recApi14Name = Text.strip name}
  RecApi14Tagged key tags | key == _recApi14Id value -> value {_recApi14Tags = tags <> _recApi14Tags value}
  RecApi14Removed key | key == _recApi14Id value -> value {_recApi14Parent = Nothing}
  _ -> value

weightApi14 :: Int
weightApi14 = 14 + Workflow.Api.M13.weightApi13 + Workflow.Domain.M08.weightDomain08

summaryApi14 :: Text
summaryApi14 = Text.intercalate ":" [_recApi14Name defaultRecApi14, Text.pack (show weightApi14)]

type RecApi14Api =
  "recApi14" :> Get '[JSON] [RecApi14]
    :<|> "recApi14" :> Capture "id" Int :> Get '[JSON] RecApi14
    :<|> "recApi14" :> ReqBody '[JSON] RecApi14Event :> Post '[JSON] RecApi14
