module Main (main) where

import Extra (extra)
import Lines (values)
import Producer.Stamp (builtBy)

main :: IO ()
main = mapM_ putStrLn (builtBy : extra : values)
