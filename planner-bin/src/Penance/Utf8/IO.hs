module Penance.Utf8.IO
  ( appendUtf8File
  , readUtf8File
  , replaceUtf8File
  , writeUtf8File
  )
where

import qualified Data.ByteString as BS
import Penance.Utf8 (decodeUtf8, encodeUtf8)
import System.Directory (renameFile)
import System.FilePath (splitFileName)
import System.IO (hClose, openBinaryTempFile)

readUtf8File :: FilePath -> IO String
readUtf8File path =
  BS.readFile path >>= either (ioError . userError . ((path ++ ": ") ++)) pure . decodeUtf8

writeUtf8File :: FilePath -> String -> IO ()
writeUtf8File path = BS.writeFile path . encodeUtf8

-- | Other programs read either the old contents or the new ones.
replaceUtf8File :: FilePath -> String -> IO ()
replaceUtf8File path contents = do
  (temporary, handle) <- uncurry openBinaryTempFile (splitFileName path)
  BS.hPut handle (encodeUtf8 contents)
  hClose handle
  renameFile temporary path

appendUtf8File :: FilePath -> String -> IO ()
appendUtf8File path = BS.appendFile path . encodeUtf8
