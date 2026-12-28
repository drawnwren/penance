{-# LANGUAGE DataKinds #-}
{-# LANGUAGE DeriveGeneric #-}
{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE TypeOperators #-}

module Workflow.Api.M06 where

import Data.Aeson (FromJSON, ToJSON)
import qualified Data.Map.Strict as Map
import Data.Text (Text)
import qualified Data.Text as Text
import GHC.Generics (Generic)
import Servant.API
import qualified Workflow.Api.M02
import qualified Workflow.Api.M01
import qualified Workflow.Domain.M19

data RecApi06 = RecApi06
  { _recApi06Id :: Int
  , _recApi06Name :: Text
  , _recApi06Tags :: [Text]
  , _recApi06Totals :: Map.Map Text Int
  , _recApi06Parent :: Maybe Int
  }
  deriving (Eq, Show, Generic)

instance FromJSON RecApi06

instance ToJSON RecApi06

data RecApi06Event
  = RecApi06Created RecApi06
  | RecApi06Renamed Int Text
  | RecApi06Tagged Int [Text]
  | RecApi06Removed Int
  deriving (Eq, Show, Generic)

instance FromJSON RecApi06Event

instance ToJSON RecApi06Event

defaultRecApi06 :: RecApi06
defaultRecApi06 =
  RecApi06
    { _recApi06Id = 6
    , _recApi06Name = "bench-salt-0"
    , _recApi06Tags = [Workflow.Api.M02.summaryApi02, Workflow.Api.M01.summaryApi01, Workflow.Domain.M19.summaryDomain19]
    , _recApi06Totals = Map.fromList [("weight", weightApi06)]
    , _recApi06Parent = Nothing
    }

applyRecApi06 :: RecApi06Event -> RecApi06 -> RecApi06
applyRecApi06 event value = case event of
  RecApi06Created new -> new
  RecApi06Renamed key name | key == _recApi06Id value -> value {_recApi06Name = Text.strip name}
  RecApi06Tagged key tags | key == _recApi06Id value -> value {_recApi06Tags = tags <> _recApi06Tags value}
  RecApi06Removed key | key == _recApi06Id value -> value {_recApi06Parent = Nothing}
  _ -> value

weightApi06 :: Int
weightApi06 = 6 + Workflow.Api.M02.weightApi02 + Workflow.Api.M01.weightApi01 + Workflow.Domain.M19.weightDomain19

summaryApi06 :: Text
summaryApi06 = Text.intercalate ":" [_recApi06Name defaultRecApi06, Text.pack (show weightApi06)]

type RecApi06Api =
  "recApi06" :> Get '[JSON] [RecApi06]
    :<|> "recApi06" :> Capture "id" Int :> Get '[JSON] RecApi06
    :<|> "recApi06" :> ReqBody '[JSON] RecApi06Event :> Post '[JSON] RecApi06
