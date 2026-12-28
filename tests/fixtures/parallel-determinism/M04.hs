{-# LANGUAGE TemplateHaskell #-}
module M04 where
import Gen
$(gen "v04" 12)
f04 :: [Int] -> String
f04 xs = let g y = \z -> y + z in concatMap (show . g 3) (filter even xs) ++ show (sum v04)
