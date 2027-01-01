{-# LANGUAGE ForeignFunctionInterface #-}

module Exported (exported) where

import Foreign.C.Types (CInt (..))

foreign export ccall exported :: CInt -> CInt

exported :: CInt -> CInt
exported = (* 2)
