{-# LANGUAGE CPP #-}

module Configured (configured) where

import Foreign.C.Types (CInt (..))

#include "config.h"

foreign import ccall unsafe "found"
  found :: CInt

-- | From the header, the compiler options, and the C file that `configure` chose.
configured :: (Int, Int, Int)
configured = (ANSWER, FROM_BUILDINFO, fromIntegral found)
