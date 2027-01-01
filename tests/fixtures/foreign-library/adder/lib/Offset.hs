module Offset (offset) where

import Language.Haskell.TH (Exp, Q, integerL, litE)

offset :: Q Exp
offset = litE (integerL 100)
