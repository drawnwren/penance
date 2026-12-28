{-# LANGUAGE TemplateHaskell #-}

module Producer.Stamp (builtBy) where

import Data.Maybe (fromMaybe)
import Language.Haskell.TH.Syntax (lift, runIO)
import System.Environment (lookupEnv)

-- | The store path of the build that really compiled this module.
builtBy :: String
builtBy = $(runIO (fromMaybe "" <$> lookupEnv "out") >>= lift)
