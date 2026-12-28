module Impl.Str (ByteString, pack, unpack, length) where

import Prelude hiding (length)
import qualified Prelude

newtype ByteString = ByteString String

pack :: String -> ByteString
pack = ByteString

unpack :: ByteString -> String
unpack (ByteString string) = string

length :: ByteString -> Int
length = Prelude.length . unpack
