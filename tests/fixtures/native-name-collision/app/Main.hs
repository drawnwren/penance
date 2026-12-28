module Main (main) where

import Codec.Compression.GZip (compress, decompress)
import Data.ByteString.Lazy.Char8 qualified as Lazy

main :: IO ()
main = Lazy.putStrLn (decompress (compress (Lazy.pack "round trip")))
