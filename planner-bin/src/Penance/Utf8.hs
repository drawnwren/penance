-- | UTF-8 for `String`. Decoding is strict: Penance does not guess what a file
-- with invalid text means.
module Penance.Utf8 (decodeUtf8, encodeUtf8) where

import qualified Data.ByteString as BS
import qualified Data.Text as Text
import qualified Data.Text.Encoding as Text

decodeUtf8 :: BS.ByteString -> Either String String
decodeUtf8 = either (const (Left "invalid UTF-8")) (Right . Text.unpack) . Text.decodeUtf8'

encodeUtf8 :: String -> BS.ByteString
encodeUtf8 = Text.encodeUtf8 . Text.pack
