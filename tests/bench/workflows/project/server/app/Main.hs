{-# LANGUAGE CPP, OverloadedStrings #-}

module Main (main) where

import qualified Data.Text.IO as Text
import Workflow.Server.M01 (summaryServer01)
import Workflow.Server.M20 (summaryServer20)

main :: IO ()
main = do
#ifdef VERBOSE
  Text.putStrLn "verbose"
#endif
  Text.putStrLn summaryServer01
  Text.putStrLn summaryServer20
