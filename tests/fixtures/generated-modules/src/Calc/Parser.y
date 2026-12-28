{
module Calc.Parser (sumOf) where

import Calc.Lexer (Token (..))
}

%name sumOf
%tokentype { Token }
%error { const (error "parse error") }

%token
  number { Number $$ }
  '+'    { Plus }

%left '+'

%%

Sum : Sum '+' Sum { $1 + $3 }
    | number      { $1 }
