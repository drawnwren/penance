{-# LANGUAGE DataKinds #-}
{-# LANGUAGE DeriveGeneric #-}
{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE TypeOperators #-}

module Workflow.Api.M13 where

import Data.Aeson (FromJSON, ToJSON)
import qualified Data.Map.Strict as Map
import Data.Text (Text)
import qualified Data.Text as Text
import GHC.Generics (Generic)
import Servant.API
import qualified Workflow.Api.M12
import qualified Workflow.Domain.M05

data RecApi13 = RecApi13
  { _recApi13Id :: Int
  , _recApi13Name :: Text
  , _recApi13Tags :: [Text]
  , _recApi13Totals :: Map.Map Text Int
  , _recApi13Parent :: Maybe Int
  }
  deriving (Eq, Show, Generic)

instance FromJSON RecApi13

instance ToJSON RecApi13

data RecApi13Event
  = RecApi13Created RecApi13
  | RecApi13Renamed Int Text
  | RecApi13Tagged Int [Text]
  | RecApi13Removed Int
  deriving (Eq, Show, Generic)

instance FromJSON RecApi13Event

instance ToJSON RecApi13Event

defaultRecApi13 :: RecApi13
defaultRecApi13 =
  RecApi13
    { _recApi13Id = 13
    , _recApi13Name = "bench-salt-0"
    , _recApi13Tags = [Workflow.Api.M12.summaryApi12, Workflow.Domain.M05.summaryDomain05]
    , _recApi13Totals = Map.fromList [("weight", weightApi13)]
    , _recApi13Parent = Nothing
    }

applyRecApi13 :: RecApi13Event -> RecApi13 -> RecApi13
applyRecApi13 event value = case event of
  RecApi13Created new -> new
  RecApi13Renamed key name | key == _recApi13Id value -> value {_recApi13Name = Text.strip name}
  RecApi13Tagged key tags | key == _recApi13Id value -> value {_recApi13Tags = tags <> _recApi13Tags value}
  RecApi13Removed key | key == _recApi13Id value -> value {_recApi13Parent = Nothing}
  _ -> value

weightApi13 :: Int
weightApi13 = 13 + Workflow.Api.M12.weightApi12 + Workflow.Domain.M05.weightDomain05

summaryApi13 :: Text
summaryApi13 = Text.intercalate ":" [_recApi13Name defaultRecApi13, Text.pack (show weightApi13)]

type RecApi13Api =
  "recApi13" :> Get '[JSON] [RecApi13]
    :<|> "recApi13" :> Capture "id" Int :> Get '[JSON] RecApi13
    :<|> "recApi13" :> ReqBody '[JSON] RecApi13Event :> Post '[JSON] RecApi13
