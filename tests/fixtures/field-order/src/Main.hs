module Main (main) where

import Chosen (chosen)

-- `LambdaCase` is in the old `extensions` field. The Prelude is there only if
-- `ImplicitPrelude` comes after `RebindableSyntax`.
main :: IO ()
main = (\case name -> putStrLn name) chosen
