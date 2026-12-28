{-# LANGUAGE DataKinds #-}
{-# LANGUAGE DeriveGeneric #-}
{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE TemplateHaskell #-}
{-# LANGUAGE TypeOperators #-}

module Workflow.Api.M05 where

import Control.Lens (makeLenses)
import Data.Aeson (FromJSON, ToJSON)
import qualified Data.Map.Strict as Map
import Data.Text (Text)
import qualified Data.Text as Text
import GHC.Generics (Generic)
import Servant.API
import qualified Workflow.Api.M04
import qualified Workflow.Domain.M16

data RecApi05 = RecApi05
  { _recApi05Id :: Int
  , _recApi05Name :: Text
  , _recApi05Tags :: [Text]
  , _recApi05Totals :: Map.Map Text Int
  , _recApi05Parent :: Maybe Int
  }
  deriving (Eq, Show, Generic)

instance FromJSON RecApi05

instance ToJSON RecApi05

data RecApi05Event
  = RecApi05Created RecApi05
  | RecApi05Renamed Int Text
  | RecApi05Tagged Int [Text]
  | RecApi05Removed Int
  deriving (Eq, Show, Generic)

instance FromJSON RecApi05Event

instance ToJSON RecApi05Event

makeLenses ''RecApi05

defaultRecApi05 :: RecApi05
defaultRecApi05 =
  RecApi05
    { _recApi05Id = 5
    , _recApi05Name = "bench-salt-0"
    , _recApi05Tags = [Workflow.Api.M04.summaryApi04, Workflow.Domain.M16.summaryDomain16]
    , _recApi05Totals = Map.fromList [("weight", weightApi05)]
    , _recApi05Parent = Nothing
    }

applyRecApi05 :: RecApi05Event -> RecApi05 -> RecApi05
applyRecApi05 event value = case event of
  RecApi05Created new -> new
  RecApi05Renamed key name | key == _recApi05Id value -> value {_recApi05Name = Text.strip name}
  RecApi05Tagged key tags | key == _recApi05Id value -> value {_recApi05Tags = tags <> _recApi05Tags value}
  RecApi05Removed key | key == _recApi05Id value -> value {_recApi05Parent = Nothing}
  _ -> value

weightApi05 :: Int
weightApi05 = 5 + Workflow.Api.M04.weightApi04 + Workflow.Domain.M16.weightDomain16

summaryApi05 :: Text
summaryApi05 = Text.intercalate ":" [_recApi05Name defaultRecApi05, Text.pack (show weightApi05)]

type RecApi05Api =
  "recApi05" :> Get '[JSON] [RecApi05]
    :<|> "recApi05" :> Capture "id" Int :> Get '[JSON] RecApi05
    :<|> "recApi05" :> ReqBody '[JSON] RecApi05Event :> Post '[JSON] RecApi05
