{-# LANGUAGE ForeignFunctionInterface, GHCForeignImportPrim, MagicHash, UnliftedFFITypes #-}

module Main (main) where

import Constants (option)
import Exported (exported)
import Foreign.C.Types (CInt (..))
import GHC.Exts (Int (..), Int#)
import Headers (name)

foreign import ccall "from_c" fromC :: IO CInt
foreign import ccall "has_zlib" hasZlib :: IO CInt
foreign import ccall "from_cxx" fromCxx :: CInt
foreign import ccall "from_asm" fromAsm :: CInt
foreign import prim "from_cmm" fromCmm :: Int# -> Int#

main :: IO ()
main = do
  putStrLn name
  print (exported 21)
  print =<< fromC
  print =<< hasZlib
  print fromCxx
  print fromAsm
  print (I# (fromCmm 1000#))
  print option
