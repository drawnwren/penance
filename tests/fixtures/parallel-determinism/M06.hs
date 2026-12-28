{-# LANGUAGE TemplateHaskell #-}
module M06 where
import Gen
$(gen "v06" 12)
f06 :: [Int] -> String
f06 xs = let g y = \z -> y + z in concatMap (show . g 3) (filter even xs) ++ show (sum v06)
