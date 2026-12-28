module Render (render, shoutQ) where

import Data.Char (toUpper)
import Language.Haskell.TH (Exp, Q, litE, stringL)

render :: String -> String
render value = '<' : (value ++ ">")

-- | Runs `render` while the caller compiles.
shoutQ :: String -> Q Exp
shoutQ = litE . stringL . render . map toUpper
