module Main (main) where

import Noted (noted)

main :: IO ()
main = do
  putStrLn ("library: " ++ noted)
  putStrLn ("program: " ++ "without the plugin")
