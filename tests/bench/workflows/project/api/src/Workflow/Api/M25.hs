{-# LANGUAGE DataKinds #-}
{-# LANGUAGE DeriveGeneric #-}
{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE TemplateHaskell #-}
{-# LANGUAGE TypeOperators #-}

module Workflow.Api.M25 where

import Control.Lens (makeLenses)
import Data.Aeson (FromJSON, ToJSON)
import qualified Data.Map.Strict as Map
import Data.Text (Text)
import qualified Data.Text as Text
import GHC.Generics (Generic)
import Servant.API
import qualified Workflow.Api.M24
import qualified Workflow.Domain.M06

data RecApi25 = RecApi25
  { _recApi25Id :: Int
  , _recApi25Name :: Text
  , _recApi25Tags :: [Text]
  , _recApi25Totals :: Map.Map Text Int
  , _recApi25Parent :: Maybe Int
  }
  deriving (Eq, Show, Generic)

instance FromJSON RecApi25

instance ToJSON RecApi25

data RecApi25Event
  = RecApi25Created RecApi25
  | RecApi25Renamed Int Text
  | RecApi25Tagged Int [Text]
  | RecApi25Removed Int
  deriving (Eq, Show, Generic)

instance FromJSON RecApi25Event

instance ToJSON RecApi25Event

makeLenses ''RecApi25

defaultRecApi25 :: RecApi25
defaultRecApi25 =
  RecApi25
    { _recApi25Id = 25
    , _recApi25Name = "bench-salt-0"
    , _recApi25Tags = [Workflow.Api.M24.summaryApi24, Workflow.Domain.M06.summaryDomain06]
    , _recApi25Totals = Map.fromList [("weight", weightApi25)]
    , _recApi25Parent = Nothing
    }

applyRecApi25 :: RecApi25Event -> RecApi25 -> RecApi25
applyRecApi25 event value = case event of
  RecApi25Created new -> new
  RecApi25Renamed key name | key == _recApi25Id value -> value {_recApi25Name = Text.strip name}
  RecApi25Tagged key tags | key == _recApi25Id value -> value {_recApi25Tags = tags <> _recApi25Tags value}
  RecApi25Removed key | key == _recApi25Id value -> value {_recApi25Parent = Nothing}
  _ -> value

weightApi25 :: Int
weightApi25 = 25 + Workflow.Api.M24.weightApi24 + Workflow.Domain.M06.weightDomain06

summaryApi25 :: Text
summaryApi25 = Text.intercalate ":" [_recApi25Name defaultRecApi25, Text.pack (show weightApi25)]

type RecApi25Api =
  "recApi25" :> Get '[JSON] [RecApi25]
    :<|> "recApi25" :> Capture "id" Int :> Get '[JSON] RecApi25
    :<|> "recApi25" :> ReqBody '[JSON] RecApi25Event :> Post '[JSON] RecApi25
