{-# LANGUAGE TemplateHaskell #-}

module Greeting (example, greeting) where

import Language.Haskell.TH.Syntax (addDependentFile, lift, runIO)

-- | Haskell files can be read too, if the package lists them.
example :: String
example =
  $( do
       addDependentFile "snippets/Example.hs"
       runIO (readFile "snippets/Example.hs") >>= lift . last . lines
   )

-- | Read while compiling.
greeting :: String
greeting =
  $( do
       addDependentFile "data/greeting.txt"
       runIO (readFile "data/greeting.txt") >>= lift . concat . lines
   )
