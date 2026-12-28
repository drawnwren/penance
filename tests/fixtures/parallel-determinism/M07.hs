{-# LANGUAGE TemplateHaskell #-}
module M07 where
import Gen
$(gen "v07" 12)
f07 :: [Int] -> String
f07 xs = let g y = \z -> y + z in concatMap (show . g 3) (filter even xs) ++ show (sum v07)
