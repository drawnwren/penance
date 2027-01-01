module Penance.Utf8.IO
  ( appendUtf8File
  , readUtf8File
  , writeUtf8File
  )
where

import qualified Data.ByteString as BS
import Penance.Utf8 (decodeUtf8, encodeUtf8)

readUtf8File :: FilePath -> IO String
readUtf8File path =
  BS.readFile path >>= either (ioError . userError . ((path ++ ": ") ++)) pure . decodeUtf8

writeUtf8File :: FilePath -> String -> IO ()
writeUtf8File path = BS.writeFile path . encodeUtf8

appendUtf8File :: FilePath -> String -> IO ()
appendUtf8File path = BS.appendFile path . encodeUtf8
