{-# LANGUAGE CApiFFI #-}

module Main (main) where

import Foreign.C.ConstPtr (ConstPtr (..))
import Foreign.C.String (peekCString)
import Foreign.C.Types (CChar, CInt (..))
import Renamed (render)
import System.Environment (lookupEnv)

foreign import ccall unsafe "penance_answer"
  answer :: CInt

foreign import capi unsafe "zlib.h zlibVersion"
  zlibVersion :: IO (ConstPtr CChar)

main :: IO ()
main = do
  putStrLn (render (show answer))
  version <- zlibVersion >>= peekCString . unConstPtr
  putStrLn (takeWhile (/= '.') version)
  lookupEnv "APP_SETTING" >>= print
