module Greeting (greeting, shout) where

import qualified Str

greeting :: Str.ByteString
greeting = Str.pack "hello"

shout :: String
shout = Str.unpack greeting ++ "!"
