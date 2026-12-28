{-# LANGUAGE TemplateHaskell #-}

module Consumer.Data (contents) where

import Language.Haskell.TH.Syntax (lift, runIO)

-- Deliberately without `addDependentFile`.
contents :: String
contents = $(runIO (readFile "src/data.txt") >>= lift . concat . lines)
