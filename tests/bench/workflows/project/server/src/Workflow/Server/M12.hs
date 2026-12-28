{-# LANGUAGE DeriveGeneric #-}
{-# LANGUAGE OverloadedStrings #-}

module Workflow.Server.M12 where

import Data.Aeson (FromJSON, ToJSON)
import qualified Data.Map.Strict as Map
import Data.Text (Text)
import qualified Data.Text as Text
import GHC.Generics (Generic)
import qualified Workflow.Server.M11
import qualified Workflow.Api.M12

data RecServer12 = RecServer12
  { _recServer12Id :: Int
  , _recServer12Name :: Text
  , _recServer12Tags :: [Text]
  , _recServer12Totals :: Map.Map Text Int
  , _recServer12Parent :: Maybe Int
  }
  deriving (Eq, Show, Generic)

instance FromJSON RecServer12

instance ToJSON RecServer12

data RecServer12Event
  = RecServer12Created RecServer12
  | RecServer12Renamed Int Text
  | RecServer12Tagged Int [Text]
  | RecServer12Removed Int
  deriving (Eq, Show, Generic)

instance FromJSON RecServer12Event

instance ToJSON RecServer12Event

defaultRecServer12 :: RecServer12
defaultRecServer12 =
  RecServer12
    { _recServer12Id = 12
    , _recServer12Name = "bench-salt-0"
    , _recServer12Tags = [Workflow.Server.M11.summaryServer11, Workflow.Api.M12.summaryApi12]
    , _recServer12Totals = Map.fromList [("weight", weightServer12)]
    , _recServer12Parent = Nothing
    }

applyRecServer12 :: RecServer12Event -> RecServer12 -> RecServer12
applyRecServer12 event value = case event of
  RecServer12Created new -> new
  RecServer12Renamed key name | key == _recServer12Id value -> value {_recServer12Name = Text.strip name}
  RecServer12Tagged key tags | key == _recServer12Id value -> value {_recServer12Tags = tags <> _recServer12Tags value}
  RecServer12Removed key | key == _recServer12Id value -> value {_recServer12Parent = Nothing}
  _ -> value

weightServer12 :: Int
weightServer12 = 12 + Workflow.Server.M11.weightServer11 + Workflow.Api.M12.weightApi12

summaryServer12 :: Text
summaryServer12 = Text.intercalate ":" [_recServer12Name defaultRecServer12, Text.pack (show weightServer12)]
