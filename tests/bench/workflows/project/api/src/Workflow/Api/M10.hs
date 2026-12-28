{-# LANGUAGE DataKinds #-}
{-# LANGUAGE DeriveGeneric #-}
{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE TemplateHaskell #-}
{-# LANGUAGE TypeOperators #-}

module Workflow.Api.M10 where

import Control.Lens (makeLenses)
import Data.Aeson (FromJSON, ToJSON)
import qualified Data.Map.Strict as Map
import Data.Text (Text)
import qualified Data.Text as Text
import GHC.Generics (Generic)
import Servant.API
import qualified Workflow.Api.M09
import qualified Workflow.Domain.M31

data RecApi10 = RecApi10
  { _recApi10Id :: Int
  , _recApi10Name :: Text
  , _recApi10Tags :: [Text]
  , _recApi10Totals :: Map.Map Text Int
  , _recApi10Parent :: Maybe Int
  }
  deriving (Eq, Show, Generic)

instance FromJSON RecApi10

instance ToJSON RecApi10

data RecApi10Event
  = RecApi10Created RecApi10
  | RecApi10Renamed Int Text
  | RecApi10Tagged Int [Text]
  | RecApi10Removed Int
  deriving (Eq, Show, Generic)

instance FromJSON RecApi10Event

instance ToJSON RecApi10Event

makeLenses ''RecApi10

defaultRecApi10 :: RecApi10
defaultRecApi10 =
  RecApi10
    { _recApi10Id = 10
    , _recApi10Name = "bench-salt-0"
    , _recApi10Tags = [Workflow.Api.M09.summaryApi09, Workflow.Domain.M31.summaryDomain31]
    , _recApi10Totals = Map.fromList [("weight", weightApi10)]
    , _recApi10Parent = Nothing
    }

applyRecApi10 :: RecApi10Event -> RecApi10 -> RecApi10
applyRecApi10 event value = case event of
  RecApi10Created new -> new
  RecApi10Renamed key name | key == _recApi10Id value -> value {_recApi10Name = Text.strip name}
  RecApi10Tagged key tags | key == _recApi10Id value -> value {_recApi10Tags = tags <> _recApi10Tags value}
  RecApi10Removed key | key == _recApi10Id value -> value {_recApi10Parent = Nothing}
  _ -> value

weightApi10 :: Int
weightApi10 = 10 + Workflow.Api.M09.weightApi09 + Workflow.Domain.M31.weightDomain31

summaryApi10 :: Text
summaryApi10 = Text.intercalate ":" [_recApi10Name defaultRecApi10, Text.pack (show weightApi10)]

type RecApi10Api =
  "recApi10" :> Get '[JSON] [RecApi10]
    :<|> "recApi10" :> Capture "id" Int :> Get '[JSON] RecApi10
    :<|> "recApi10" :> ReqBody '[JSON] RecApi10Event :> Post '[JSON] RecApi10
