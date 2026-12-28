module Num (num) where

import Count (count)
import qualified Str

num :: Str.ByteString -> Int
num = count . Str.length
