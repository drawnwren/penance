module ReadTwice (readTwice) where

import Getter (makeGettableStateVar)

readTwice :: IO a -> IO (a, a)
readTwice action = (,) <$> getter <*> getter
  where
    getter = makeGettableStateVar action
