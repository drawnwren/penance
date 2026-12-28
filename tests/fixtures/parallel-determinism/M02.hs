{-# LANGUAGE TemplateHaskell #-}
module M02 where
import Gen
$(gen "v02" 12)
f02 :: [Int] -> String
f02 xs = let g y = \z -> y + z in concatMap (show . g 3) (filter even xs) ++ show (sum v02)
