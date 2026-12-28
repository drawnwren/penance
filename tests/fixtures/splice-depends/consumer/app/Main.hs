module Main (main) where

import Consumer (values)

main :: IO ()
main = mapM_ putStrLn values
