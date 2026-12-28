{-# LANGUAGE TemplateHaskell #-}

module App.Splice (spliced) where

import Render (shoutQ)

spliced :: String
spliced = $(shoutQ "spliced")
