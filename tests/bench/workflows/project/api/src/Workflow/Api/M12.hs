{-# LANGUAGE DataKinds #-}
{-# LANGUAGE DeriveGeneric #-}
{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE TypeOperators #-}

module Workflow.Api.M12 where

import Data.Aeson (FromJSON, ToJSON)
import qualified Data.Map.Strict as Map
import Data.Text (Text)
import qualified Data.Text as Text
import GHC.Generics (Generic)
import Servant.API
import qualified Workflow.Api.M11
import qualified Workflow.Domain.M02

data RecApi12 = RecApi12
  { _recApi12Id :: Int
  , _recApi12Name :: Text
  , _recApi12Tags :: [Text]
  , _recApi12Totals :: Map.Map Text Int
  , _recApi12Parent :: Maybe Int
  }
  deriving (Eq, Show, Generic)

instance FromJSON RecApi12

instance ToJSON RecApi12

data RecApi12Event
  = RecApi12Created RecApi12
  | RecApi12Renamed Int Text
  | RecApi12Tagged Int [Text]
  | RecApi12Removed Int
  deriving (Eq, Show, Generic)

instance FromJSON RecApi12Event

instance ToJSON RecApi12Event

defaultRecApi12 :: RecApi12
defaultRecApi12 =
  RecApi12
    { _recApi12Id = 12
    , _recApi12Name = "bench-salt-0"
    , _recApi12Tags = [Workflow.Api.M11.summaryApi11, Workflow.Domain.M02.summaryDomain02]
    , _recApi12Totals = Map.fromList [("weight", weightApi12)]
    , _recApi12Parent = Nothing
    }

applyRecApi12 :: RecApi12Event -> RecApi12 -> RecApi12
applyRecApi12 event value = case event of
  RecApi12Created new -> new
  RecApi12Renamed key name | key == _recApi12Id value -> value {_recApi12Name = Text.strip name}
  RecApi12Tagged key tags | key == _recApi12Id value -> value {_recApi12Tags = tags <> _recApi12Tags value}
  RecApi12Removed key | key == _recApi12Id value -> value {_recApi12Parent = Nothing}
  _ -> value

weightApi12 :: Int
weightApi12 = 12 + Workflow.Api.M11.weightApi11 + Workflow.Domain.M02.weightDomain02

summaryApi12 :: Text
summaryApi12 = Text.intercalate ":" [_recApi12Name defaultRecApi12, Text.pack (show weightApi12)]

type RecApi12Api =
  "recApi12" :> Get '[JSON] [RecApi12]
    :<|> "recApi12" :> Capture "id" Int :> Get '[JSON] RecApi12
    :<|> "recApi12" :> ReqBody '[JSON] RecApi12Event :> Post '[JSON] RecApi12
