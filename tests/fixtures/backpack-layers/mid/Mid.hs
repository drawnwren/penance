module Mid (mid) where

import Low (low)
import Num (num)
import qualified Str

mid :: (String, Int)
mid = (Str.unpack low, num low)
