module Wrapped (ByteString, pack, unpack, length) where

import qualified Inner
import Prelude hiding (length)

newtype ByteString = ByteString Inner.ByteString

pack :: String -> ByteString
pack string = ByteString (Inner.pack ("<" ++ string ++ ">"))

unpack :: ByteString -> String
unpack (ByteString inner) = Inner.unpack inner

length :: ByteString -> Int
length (ByteString inner) = Inner.length inner
