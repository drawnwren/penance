module Main (main) where

import Numeric.AShape (corners, shapeSize)
import Numeric.Kind (Kind (..))

main :: IO ()
main = print (map corners [KindSquare, KindTriangle], shapeSize)
