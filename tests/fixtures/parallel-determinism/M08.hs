{-# LANGUAGE TemplateHaskell #-}
module M08 where
import Gen
$(gen "v08" 12)
f08 :: [Int] -> String
f08 xs = let g y = \z -> y + z in concatMap (show . g 3) (filter even xs) ++ show (sum v08)
