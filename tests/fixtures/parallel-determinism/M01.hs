{-# LANGUAGE TemplateHaskell #-}
module M01 where
import Gen
$(gen "v01" 12)
f01 :: [Int] -> String
f01 xs = let g y = \z -> y + z in concatMap (show . g 3) (filter even xs) ++ show (sum v01)
