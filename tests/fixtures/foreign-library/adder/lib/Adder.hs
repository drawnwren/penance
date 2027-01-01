{-# LANGUAGE ForeignFunctionInterface #-}
{-# LANGUAGE TemplateHaskell #-}

module Adder where

import Core (add)
import Foreign.C.Types (CInt (..))
import Offset (offset)

adderAdd :: CInt -> CInt -> CInt
adderAdd x y = fromIntegral (add (fromIntegral x) (fromIntegral y) + $offset)

foreign export ccall adderAdd :: CInt -> CInt -> CInt
