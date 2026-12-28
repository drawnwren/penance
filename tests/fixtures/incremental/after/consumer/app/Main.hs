module Main (main) where

import Consumer.Added (added)
import Lines (values)
import Producer.Stamp (builtBy)

main :: IO ()
main = mapM_ putStrLn (builtBy : added : values)
