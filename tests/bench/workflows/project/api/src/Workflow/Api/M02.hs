{-# LANGUAGE DataKinds #-}
{-# LANGUAGE DeriveGeneric #-}
{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE TypeOperators #-}

module Workflow.Api.M02 where

import Data.Aeson (FromJSON, ToJSON)
import qualified Data.Map.Strict as Map
import Data.Text (Text)
import qualified Data.Text as Text
import GHC.Generics (Generic)
import Servant.API
import qualified Workflow.Api.M01
import qualified Workflow.Domain.M07

data RecApi02 = RecApi02
  { _recApi02Id :: Int
  , _recApi02Name :: Text
  , _recApi02Tags :: [Text]
  , _recApi02Totals :: Map.Map Text Int
  , _recApi02Parent :: Maybe Int
  }
  deriving (Eq, Show, Generic)

instance FromJSON RecApi02

instance ToJSON RecApi02

data RecApi02Event
  = RecApi02Created RecApi02
  | RecApi02Renamed Int Text
  | RecApi02Tagged Int [Text]
  | RecApi02Removed Int
  deriving (Eq, Show, Generic)

instance FromJSON RecApi02Event

instance ToJSON RecApi02Event

defaultRecApi02 :: RecApi02
defaultRecApi02 =
  RecApi02
    { _recApi02Id = 2
    , _recApi02Name = "bench-salt-0"
    , _recApi02Tags = [Workflow.Api.M01.summaryApi01, Workflow.Domain.M07.summaryDomain07]
    , _recApi02Totals = Map.fromList [("weight", weightApi02)]
    , _recApi02Parent = Nothing
    }

applyRecApi02 :: RecApi02Event -> RecApi02 -> RecApi02
applyRecApi02 event value = case event of
  RecApi02Created new -> new
  RecApi02Renamed key name | key == _recApi02Id value -> value {_recApi02Name = Text.strip name}
  RecApi02Tagged key tags | key == _recApi02Id value -> value {_recApi02Tags = tags <> _recApi02Tags value}
  RecApi02Removed key | key == _recApi02Id value -> value {_recApi02Parent = Nothing}
  _ -> value

weightApi02 :: Int
weightApi02 = 2 + Workflow.Api.M01.weightApi01 + Workflow.Domain.M07.weightDomain07

summaryApi02 :: Text
summaryApi02 = Text.intercalate ":" [_recApi02Name defaultRecApi02, Text.pack (show weightApi02)]

type RecApi02Api =
  "recApi02" :> Get '[JSON] [RecApi02]
    :<|> "recApi02" :> Capture "id" Int :> Get '[JSON] RecApi02
    :<|> "recApi02" :> ReqBody '[JSON] RecApi02Event :> Post '[JSON] RecApi02
