{-# LANGUAGE DataKinds #-}
{-# LANGUAGE DeriveGeneric #-}
{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE TemplateHaskell #-}
{-# LANGUAGE TypeOperators #-}

module Workflow.Api.M20 where

import Control.Lens (makeLenses)
import Data.Aeson (FromJSON, ToJSON)
import qualified Data.Map.Strict as Map
import Data.Text (Text)
import qualified Data.Text as Text
import GHC.Generics (Generic)
import Servant.API
import qualified Workflow.Api.M19
import qualified Workflow.Domain.M26

data RecApi20 = RecApi20
  { _recApi20Id :: Int
  , _recApi20Name :: Text
  , _recApi20Tags :: [Text]
  , _recApi20Totals :: Map.Map Text Int
  , _recApi20Parent :: Maybe Int
  }
  deriving (Eq, Show, Generic)

instance FromJSON RecApi20

instance ToJSON RecApi20

data RecApi20Event
  = RecApi20Created RecApi20
  | RecApi20Renamed Int Text
  | RecApi20Tagged Int [Text]
  | RecApi20Removed Int
  deriving (Eq, Show, Generic)

instance FromJSON RecApi20Event

instance ToJSON RecApi20Event

makeLenses ''RecApi20

defaultRecApi20 :: RecApi20
defaultRecApi20 =
  RecApi20
    { _recApi20Id = 20
    , _recApi20Name = "bench-salt-0"
    , _recApi20Tags = [Workflow.Api.M19.summaryApi19, Workflow.Domain.M26.summaryDomain26]
    , _recApi20Totals = Map.fromList [("weight", weightApi20)]
    , _recApi20Parent = Nothing
    }

applyRecApi20 :: RecApi20Event -> RecApi20 -> RecApi20
applyRecApi20 event value = case event of
  RecApi20Created new -> new
  RecApi20Renamed key name | key == _recApi20Id value -> value {_recApi20Name = Text.strip name}
  RecApi20Tagged key tags | key == _recApi20Id value -> value {_recApi20Tags = tags <> _recApi20Tags value}
  RecApi20Removed key | key == _recApi20Id value -> value {_recApi20Parent = Nothing}
  _ -> value

weightApi20 :: Int
weightApi20 = 20 + Workflow.Api.M19.weightApi19 + Workflow.Domain.M26.weightDomain26

summaryApi20 :: Text
summaryApi20 = Text.intercalate ":" [_recApi20Name defaultRecApi20, Text.pack (show weightApi20)]

type RecApi20Api =
  "recApi20" :> Get '[JSON] [RecApi20]
    :<|> "recApi20" :> Capture "id" Int :> Get '[JSON] RecApi20
    :<|> "recApi20" :> ReqBody '[JSON] RecApi20Event :> Post '[JSON] RecApi20
