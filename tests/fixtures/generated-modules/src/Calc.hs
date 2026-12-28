module Calc (calculate) where

import Calc.Lexer (alexScanTokens)
import Calc.Parser (sumOf)

calculate :: String -> Int
calculate = sumOf . alexScanTokens
