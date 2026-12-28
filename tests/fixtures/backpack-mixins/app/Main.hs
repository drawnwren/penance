module Main (main) where

import Data.List (ownList)
import qualified Greeting.Lazy
import qualified Greeting.Strict
import qualified Lazy
import ReadTwice (readTwice)
import qualified Strict

main :: IO ()
main = do
  print (Strict.length Greeting.Strict.greeting, Greeting.Strict.shout)
  print (Lazy.toStrict Greeting.Lazy.greeting == Greeting.Strict.greeting, Greeting.Lazy.shout)
  readTwice (pure ownList) >>= print
