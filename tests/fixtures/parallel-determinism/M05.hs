{-# LANGUAGE TemplateHaskell #-}
module M05 where
import Gen
$(gen "v05" 12)
f05 :: [Int] -> String
f05 xs = let g y = \z -> y + z in concatMap (show . g 3) (filter even xs) ++ show (sum v05)
