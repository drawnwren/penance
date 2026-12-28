{-# LANGUAGE TemplateHaskell #-}

module Consumer (values) where

import Helper (helper)
import Language.Haskell.TH.Syntax (lift)
import Other (other)
import Plain (plain)

values :: [String]
values = [$(lift helper), other, plain]
