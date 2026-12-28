{-# LANGUAGE CPP #-}

module Main (main) where

#include "limits_demo.h"

import Calc (calculate)
import Greeting (example, greeting)
import Limits (limit)
import Shipped (shipped)

main :: IO ()
main = do
  print (calculate "1 + 2 + 39")
  putStrLn greeting
  print (limit == DEMO_LIMIT)
  shipped >>= putStrLn
  putStrLn example
