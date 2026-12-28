{-# LANGUAGE TemplateHaskell #-}

-- | Generated top-level names carry compiler uniques, which are the part of
-- GHC's output most sensitive to the order in which modules are compiled.
module Gen where

import Control.Monad (forM)
import Language.Haskell.TH

gen :: String -> Int -> Q [Dec]
gen base count = do
  names <- forM [1 .. count] $ \index -> newName ("hidden" ++ show index)
  typeName <- newName "T"
  conName <- newName "C"
  pure $
    concat
      [ [ SigD name (ConT (mkName "Int"))
        , ValD (VarP name) (NormalB (LitE (IntegerL index))) []
        ]
      | (name, index) <- zip names [1 ..]
      ]
      ++ [ DataD [] typeName [] Nothing [NormalC conName []] [DerivClause Nothing [ConT (mkName "Show")]]
         , ValD (VarP (mkName base)) (NormalB (ListE (map VarE names))) []
         ]
