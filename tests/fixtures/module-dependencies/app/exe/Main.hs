module Main (main) where

import App.Plain (plain)
import App.Splice (spliced)
import App.State (current)

main :: IO ()
main = do
  putStrLn plain
  putStrLn spliced
  current >>= print
