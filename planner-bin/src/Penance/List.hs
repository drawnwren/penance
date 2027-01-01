-- | Small functions on lists and strings that several modules need.
module Penance.List
  ( chunksOf
  , replace
  , sortNub
  , splitOn
  , trim
  )
where

import Data.Char (isSpace)
import Data.List (dropWhileEnd, stripPrefix)
import qualified Data.Set as Set

chunksOf :: Int -> [a] -> [[a]]
chunksOf _ [] = []
chunksOf size values =
  let (prefix, suffix) = splitAt size values
   in prefix : chunksOf size suffix

-- | Every @old@ in a list becomes @new@.
replace :: Eq a => [a] -> [a] -> [a] -> [a]
replace old new = go
  where
    go [] = []
    go text@(first : rest) = maybe (first : go rest) ((new ++) . go) (stripPrefix old text)

sortNub :: Ord a => [a] -> [a]
sortNub = Set.toAscList . Set.fromList

splitOn :: Eq a => a -> [a] -> [[a]]
splitOn separator value =
  case break (== separator) value of
    (part, _ : rest) -> part : splitOn separator rest
    (part, []) -> [part]

trim :: String -> String
trim = dropWhileEnd isSpace . dropWhile isSpace
