{-# LANGUAGE DuplicateRecordFields #-}

module Main (main) where

import qualified GHC.Generics as GHC
import Generics.SOP (Generic, HasDatatypeInfo)
import Generics.SOP.Record.SubTyping (cast)

data Full = Full {name :: String, count :: Int}
  deriving (GHC.Generic)

instance Generic Full

instance HasDatatypeInfo Full

data Part = Part {name :: String}
  deriving (GHC.Generic)

instance Generic Part

instance HasDatatypeInfo Part

main :: IO ()
main = case cast (Full "relaxed" 1) of Part value -> putStrLn value
