module App.State (current) where

import Data.StateVar (get, makeGettableStateVar)

current :: IO Int
current = get (makeGettableStateVar (pure 7))
