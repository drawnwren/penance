module Penance.CabalLex
  ( LogicalLine (..)
  , collectContinuation
  , logicalLines
  , splitField
  , trimCommas
  , withoutFields
  )
where

import Data.Char (isSpace, toLower)
import Data.List (intercalate, isPrefixOf)
import Penance.List (trim)

data LogicalLine = LogicalLine
  { logicalNumber :: Int
  , logicalIndent :: Int
  , logicalText :: String
  }
  deriving (Eq, Show)

logicalLines :: String -> [LogicalLine]
logicalLines text =
  [ LogicalLine number (length (takeWhile isSpace uncommented)) (trim uncommented)
  | (number, raw) <- zip [1 ..] (lines text)
  , let uncommented = stripComment raw
  , not (null (trim uncommented))
  ]

-- | Cabal comments occupy a whole line; a later @--@ belongs to the field value.
stripComment :: String -> String
stripComment text
  | "--" `isPrefixOf` dropWhile isSpace text = ""
  | otherwise = text

splitField :: String -> LogicalLine -> Either String (String, String)
splitField context line =
  case break (== ':') (logicalText line) of
    (field, _ : value) -> Right (trim field, trim value)
    _ ->
      Left
        ( context
            ++ " line "
            ++ show (logicalNumber line)
            ++ ": expected `key: value`, got `"
            ++ logicalText line
            ++ "`"
        )

collectContinuation :: Int -> String -> [LogicalLine] -> (String, [LogicalLine])
collectContinuation fieldIndent firstValue allLines =
  let (continuation, remaining) = spanValue fieldIndent allLines
      values = filter (not . null) (trim firstValue : map (trim . logicalText) continuation)
   in (intercalate "\n" values, remaining)

-- | The lines after that of a field which still belong to its value.
spanValue :: Int -> [LogicalLine] -> ([LogicalLine], [LogicalLine])
spanValue fieldIndent = span ((> fieldIndent) . logicalIndent)

-- | The text without the top-level fields of these names.
withoutFields :: [String] -> String -> String
withoutFields names text =
  unlines [line | (number, line) <- zip [1 ..] (lines text), number `notElem` dropped (logicalLines text)]
  where
    dropped [] = []
    dropped (line : rest)
      | logicalIndent line == 0
      , Right (name, _) <- splitField "" line
      , map toLower name `elem` names =
          let (value, remaining) = spanValue 0 rest in map logicalNumber (line : value) ++ dropped remaining
      | otherwise = dropped rest

trimCommas :: String -> String
trimCommas = dropWhile (== ',') . reverse . dropWhile (== ',') . reverse
