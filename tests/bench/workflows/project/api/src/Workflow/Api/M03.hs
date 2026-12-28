{-# LANGUAGE DataKinds #-}
{-# LANGUAGE DeriveGeneric #-}
{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE TypeOperators #-}

module Workflow.Api.M03 where

import Data.Aeson (FromJSON, ToJSON)
import qualified Data.Map.Strict as Map
import Data.Text (Text)
import qualified Data.Text as Text
import GHC.Generics (Generic)
import Servant.API
import qualified Workflow.Api.M02
import qualified Workflow.Domain.M10

data RecApi03 = RecApi03
  { _recApi03Id :: Int
  , _recApi03Name :: Text
  , _recApi03Tags :: [Text]
  , _recApi03Totals :: Map.Map Text Int
  , _recApi03Parent :: Maybe Int
  }
  deriving (Eq, Show, Generic)

instance FromJSON RecApi03

instance ToJSON RecApi03

data RecApi03Event
  = RecApi03Created RecApi03
  | RecApi03Renamed Int Text
  | RecApi03Tagged Int [Text]
  | RecApi03Removed Int
  deriving (Eq, Show, Generic)

instance FromJSON RecApi03Event

instance ToJSON RecApi03Event

defaultRecApi03 :: RecApi03
defaultRecApi03 =
  RecApi03
    { _recApi03Id = 3
    , _recApi03Name = "bench-salt-0"
    , _recApi03Tags = [Workflow.Api.M02.summaryApi02, Workflow.Domain.M10.summaryDomain10]
    , _recApi03Totals = Map.fromList [("weight", weightApi03)]
    , _recApi03Parent = Nothing
    }

applyRecApi03 :: RecApi03Event -> RecApi03 -> RecApi03
applyRecApi03 event value = case event of
  RecApi03Created new -> new
  RecApi03Renamed key name | key == _recApi03Id value -> value {_recApi03Name = Text.strip name}
  RecApi03Tagged key tags | key == _recApi03Id value -> value {_recApi03Tags = tags <> _recApi03Tags value}
  RecApi03Removed key | key == _recApi03Id value -> value {_recApi03Parent = Nothing}
  _ -> value

weightApi03 :: Int
weightApi03 = 3 + Workflow.Api.M02.weightApi02 + Workflow.Domain.M10.weightDomain10

summaryApi03 :: Text
summaryApi03 = Text.intercalate ":" [_recApi03Name defaultRecApi03, Text.pack (show weightApi03)]

type RecApi03Api =
  "recApi03" :> Get '[JSON] [RecApi03]
    :<|> "recApi03" :> Capture "id" Int :> Get '[JSON] RecApi03
    :<|> "recApi03" :> ReqBody '[JSON] RecApi03Event :> Post '[JSON] RecApi03
