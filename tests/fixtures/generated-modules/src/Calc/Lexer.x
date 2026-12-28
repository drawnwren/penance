{
module Calc.Lexer (Token (..), alexScanTokens) where
}

%wrapper "basic"

tokens :-
  $white+ ;
  [0-9]+ { Number . read }
  "+"    { const Plus }

{
data Token = Number Int | Plus
  deriving (Eq, Show)
}
