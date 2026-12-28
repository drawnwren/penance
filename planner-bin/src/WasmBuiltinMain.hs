{-# LANGUAGE ForeignFunctionInterface #-}

-- | Entry point for @builtins.wasm@. The argument is an attribute set:
--
--   * @lock@: the text of @penance.lock@
--   * @readSource@: a function from a path below the project root to @"+"@
--     followed by the file's text, or @""@ if there is no such file
--
-- The result is JSON text: @{"project": ...}@, or @{"error": message}@ so that
-- the caller can raise an ordinary Nix error.
module Main (main) where

import qualified Data.ByteString as BS
import qualified Data.ByteString.Internal as Internal
import qualified Data.ByteString.Unsafe as Unsafe
import Data.Word (Word32, Word8)
import Foreign.Marshal.Utils (with)
import Foreign.Ptr (Ptr, castPtr, nullPtr)
import qualified Penance.Json as Json
import Penance.ProjectLowerer (lowerProject)
import Penance.Utf8 (decodeUtf8, encodeUtf8)
import System.Environment (getArgs)
import Text.Read (readMaybe)

type ValueId = Word32

foreign import ccall unsafe "copy_string"
  copyString :: ValueId -> Ptr Word8 -> Word32 -> IO Word32

foreign import ccall unsafe "make_string"
  makeString :: Ptr Word8 -> Word32 -> IO ValueId

foreign import ccall unsafe "get_attr"
  getAttr :: ValueId -> Ptr Word8 -> Word32 -> IO ValueId

-- Nix may re-enter the evaluator here, but never this module instance.
foreign import ccall unsafe "call_function"
  callFunction :: ValueId -> Ptr ValueId -> Word32 -> IO ValueId

foreign import ccall unsafe "return_to_nix"
  returnToNix :: ValueId -> IO ()

foreign import ccall unsafe "panic"
  panicNix :: Ptr Word8 -> Word32 -> IO ()

main :: IO ()
main = do
  args <- getArgs
  case args of
    [valueText] | Just input <- readMaybe valueText -> plan input
    _ -> abortToNix "expected one Nix value id"

plan :: ValueId -> IO ()
plan input = do
  lockText <- attribute input "lock" >>= readNixString
  readSource <- attribute input "readSource"
  lowered <-
    case decodeUtf8 (BS.unpack lockText) >>= Json.parseJson of
      Left err -> pure (Left ("penance.lock: " ++ err))
      Right lock -> lowerProject (sourceReader readSource) lock
  let result = either (\err -> ("error", Json.string err)) ((,) "project") lowered
  withText (Json.renderJson (Json.object [result])) makeString >>= returnToNix

sourceReader :: ValueId -> FilePath -> IO (Maybe BS.ByteString)
sourceReader readSource path = do
  argument <- withText path makeString
  contents <- with argument (\arguments -> callFunction readSource arguments 1) >>= readNixString
  pure (snd <$> BS.uncons contents)

attribute :: ValueId -> String -> IO ValueId
attribute value name = withText name (getAttr value)

readNixString :: ValueId -> IO BS.ByteString
readNixString value = do
  size <- copyString value nullPtr 0
  Internal.create (fromIntegral size) $ \buffer -> do
    actual <- copyString value buffer size
    if actual == size then pure () else abortToNix "copy_string returned an inconsistent length"

withText :: String -> (Ptr Word8 -> Word32 -> IO a) -> IO a
withText text use =
  Unsafe.unsafeUseAsCStringLen (BS.pack (encodeUtf8 text)) $ \(bytes, size) ->
    use (castPtr bytes) (fromIntegral size)

abortToNix :: String -> IO a
abortToNix message = do
  withText ("penance: " ++ message) panicNix
  fail message
