{-# LANGUAGE DataKinds #-}
{-# LANGUAGE DeriveGeneric #-}
{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE TypeOperators #-}

module Workflow.Api.M07 where

import Data.Aeson (FromJSON, ToJSON)
import qualified Data.Map.Strict as Map
import Data.Text (Text)
import qualified Data.Text as Text
import GHC.Generics (Generic)
import Servant.API
import qualified Workflow.Api.M06
import qualified Workflow.Domain.M22

data RecApi07 = RecApi07
  { _recApi07Id :: Int
  , _recApi07Name :: Text
  , _recApi07Tags :: [Text]
  , _recApi07Totals :: Map.Map Text Int
  , _recApi07Parent :: Maybe Int
  }
  deriving (Eq, Show, Generic)

instance FromJSON RecApi07

instance ToJSON RecApi07

data RecApi07Event
  = RecApi07Created RecApi07
  | RecApi07Renamed Int Text
  | RecApi07Tagged Int [Text]
  | RecApi07Removed Int
  deriving (Eq, Show, Generic)

instance FromJSON RecApi07Event

instance ToJSON RecApi07Event

defaultRecApi07 :: RecApi07
defaultRecApi07 =
  RecApi07
    { _recApi07Id = 7
    , _recApi07Name = "bench-salt-0"
    , _recApi07Tags = [Workflow.Api.M06.summaryApi06, Workflow.Domain.M22.summaryDomain22]
    , _recApi07Totals = Map.fromList [("weight", weightApi07)]
    , _recApi07Parent = Nothing
    }

applyRecApi07 :: RecApi07Event -> RecApi07 -> RecApi07
applyRecApi07 event value = case event of
  RecApi07Created new -> new
  RecApi07Renamed key name | key == _recApi07Id value -> value {_recApi07Name = Text.strip name}
  RecApi07Tagged key tags | key == _recApi07Id value -> value {_recApi07Tags = tags <> _recApi07Tags value}
  RecApi07Removed key | key == _recApi07Id value -> value {_recApi07Parent = Nothing}
  _ -> value

weightApi07 :: Int
weightApi07 = 7 + Workflow.Api.M06.weightApi06 + Workflow.Domain.M22.weightDomain22

summaryApi07 :: Text
summaryApi07 = Text.intercalate ":" [_recApi07Name defaultRecApi07, Text.pack (show weightApi07)]

type RecApi07Api =
  "recApi07" :> Get '[JSON] [RecApi07]
    :<|> "recApi07" :> Capture "id" Int :> Get '[JSON] RecApi07
    :<|> "recApi07" :> ReqBody '[JSON] RecApi07Event :> Post '[JSON] RecApi07
