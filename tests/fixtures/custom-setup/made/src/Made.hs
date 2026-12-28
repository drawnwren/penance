{-# LANGUAGE CPP #-}

module Made (made) where

import Configured (configured)
import Made.Early (early)
import Made.Late (late)

made :: ([String], (Int, Int, Int))
made = ([early, late, FROM_HOOK], configured)
