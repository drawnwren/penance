{-# LANGUAGE TemplateHaskell #-}

module Splice (splice) where

import Language.Haskell.TH.Syntax (lift)
import Producer (spliced)

splice :: String
splice = $(lift spliced)
