{-# LANGUAGE ForeignFunctionInterface #-}

module ForeignAnswer
  ( foreignAnswer
  ) where

import Foreign.C.Types (CInt (..))

-- The C code includes the header that GHC writes for this.
penanceBase :: IO CInt
penanceBase = pure 40

foreign export ccall penanceBase :: IO CInt

foreign import ccall safe "penance_foreign_answer"
  cForeignAnswer :: IO CInt

foreignAnswer :: IO Int
foreignAnswer = fromIntegral <$> cForeignAnswer
