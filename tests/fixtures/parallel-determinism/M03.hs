{-# LANGUAGE TemplateHaskell #-}
module M03 where
import Gen
$(gen "v03" 12)
f03 :: [Int] -> String
f03 xs = let g y = \z -> y + z in concatMap (show . g 3) (filter even xs) ++ show (sum v03)
