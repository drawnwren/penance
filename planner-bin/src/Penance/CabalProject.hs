module Penance.CabalProject
  ( CabalProject (..)
  , parseCabalProject
  , qualifyConstraintForAllScopes
  )
where

import Data.Char (isAlphaNum, toLower)
import Data.List (sort)
import Penance.BoundRelaxation (AllowNewer, parseAllowNewer)
import Penance.CabalLex
  ( LogicalLine (..)
  , collectContinuation
  , logicalLines
  , sortNub
  , splitField
  , trim
  , trimCommas
  )

data CabalProject = CabalProject
  { projectPackages :: [FilePath]
  , projectOptionalPackages :: [FilePath]
  , projectSourceRepos :: [[(String, String)]]
  , projectIndexState :: Maybe String
  , projectConstraints :: [String]
  , projectAllowNewer :: [AllowNewer]
  }
  deriving (Eq, Show)

parseCabalProject :: String -> Either String CabalProject
parseCabalProject text = go (logicalLines text) [] [] [] Nothing [] []
  where
    go [] packages optionalPackages repos indexState constraints allowNewer =
      Right
        CabalProject
          { projectPackages = sortNub packages
          , projectOptionalPackages = sortNub optionalPackages
          , projectSourceRepos = sort repos
          , projectIndexState = indexState
          , projectConstraints = sortNub constraints
          , projectAllowNewer = sortNub allowNewer
          }
    go (line : rest) packages optionalPackages repos indexState constraints allowNewer
      | logicalIndent line /= 0 = malformed line
      | map toLower (logicalText line) == "source-repository-package" = do
          (repo, remaining) <- parseSourceRepo rest []
          go remaining packages optionalPackages (sort repo : repos) indexState constraints allowNewer
      | isIgnoredStanza (logicalText line) =
          go (dropWhile ((> 0) . logicalIndent) rest) packages optionalPackages repos indexState constraints allowNewer
      | otherwise = do
          (field, firstValue) <- splitField "cabal.project" line
          let normalizedField = map toLower field
              (value, remaining) = collectContinuation (logicalIndent line) firstValue rest
          case normalizedField of
            "packages" ->
              go
                remaining
                (splitPackageWords value ++ packages)
                optionalPackages
                repos
                indexState
                constraints
                allowNewer
            "optional-packages" ->
              go
                remaining
                packages
                (splitPackageWords value ++ optionalPackages)
                repos
                indexState
                constraints
                allowNewer
            "index-state" ->
              go remaining packages optionalPackages repos (Just (trim value)) constraints allowNewer
            "constraints" ->
              go
                remaining
                packages
                optionalPackages
                repos
                indexState
                (splitConstraintValues value ++ constraints)
                allowNewer
            "allow-newer" -> do
              entries <- traverse (relaxation (line : rest)) (relaxationValues value)
              go remaining packages optionalPackages repos indexState constraints (entries ++ allowNewer)
            "allow-older"
              | null (relaxationValues value) ->
                  go remaining packages optionalPackages repos indexState constraints allowNewer
              | otherwise ->
                  Left (atLine line ++ "allow-older is not supported; locked builds keep lower bounds")
            _
              | normalizedField `elem` ignoredProjectFields ->
                  go remaining packages optionalPackages repos indexState constraints allowNewer
              | otherwise ->
                  Left
                    ( "cabal.project line "
                        ++ show (logicalNumber line)
                        ++ ": unsupported construct `"
                        ++ field
                        ++ "`"
                    )
      where
        malformed bad =
          Left
            ( "cabal.project line "
                ++ show (logicalNumber bad)
                ++ ": expected `key: value`, got `"
                ++ logicalText bad
                ++ "`"
            )

    parseSourceRepo allLines fields =
      case allLines of
        [] -> Right (fields, [])
        line : rest
          | logicalIndent line == 0 -> Right (fields, allLines)
          | otherwise -> do
              (field, firstValue) <- splitField "cabal.project" line
              let (value, remaining) = collectContinuation (logicalIndent line) firstValue rest
              parseSourceRepo remaining (insertField (map toLower field) value fields)

ignoredProjectFields :: [String]
ignoredProjectFields =
  [ "with-compiler"
  , "repository"
  , "remote-repo-cache"
  , "jobs"
  , "package"
  , "program-options"
  , "optimization"
  , "tests"
  , "benchmarks"
  ]

-- | Sections such as @package foo@ have no colon. Cabal applies them while
-- solving; none of their fields affect the project inventory.
isIgnoredStanza :: String -> Bool
isIgnoredStanza text =
  case words (map toLower text) of
    ["package", name] -> ':' `notElem` name
    ["repository", name] -> ':' `notElem` name
    ["program-options"] -> True
    ["program-locations"] -> True
    _ -> False

-- | Cabal's @none@ is the default, so it adds no entries.
relaxationValues :: String -> [String]
relaxationValues = filter ((/= "none") . map toLower) . splitConstraintValues

-- | Parse an entry, blaming the line it is written on.
relaxation :: [LogicalLine] -> String -> Either String AllowNewer
relaxation fieldLines entry =
  either (Left . (location ++)) Right (parseAllowNewer entry)
  where
    location =
      case [line | (line, text) <- zip fieldLines texts, entry `elem` splitConstraintValues text] of
        line : _ -> atLine line
        [] -> concatMap atLine (take 1 fieldLines)
    -- The first line starts with the field name.
    texts = zipWith ($) (drop 1 . dropWhile (/= ':') : repeat id) (map logicalText fieldLines)

atLine :: LogicalLine -> String
atLine line = "cabal.project line " ++ show (logicalNumber line) ++ ": "

splitPackageWords :: String -> [FilePath]
splitPackageWords = filter (not . null) . map trimCommas . words

splitConstraintValues :: String -> [String]
splitConstraintValues = reverse . finish . foldl step ([], [], 0)
  where
    step :: ([String], String, Int) -> Char -> ([String], String, Int)
    step (values, current, depth) character =
      case character of
        ','
          | depth == 0 -> (emit values current, [], depth)
        '{' -> (values, character : current, depth + 1)
        '(' -> (values, character : current, depth + 1)
        '[' -> (values, character : current, depth + 1)
        '}'
          | depth > 0 -> (values, character : current, depth - 1)
        ')'
          | depth > 0 -> (values, character : current, depth - 1)
        ']'
          | depth > 0 -> (values, character : current, depth - 1)
        '\n' -> (values, ' ' : current, depth)
        _ -> (values, character : current, depth)

    finish (values, current, _depth) = emit values current
    emit values current =
      case trim (reverse current) of
        "" -> values
        value -> value : values

qualifyConstraintForAllScopes :: String -> String
qualifyConstraintForAllScopes constraint =
  case span isSubjectChar constraint of
    (subject, rest)
      | any (`elem` subject) ".:" -> constraint
      | otherwise -> "any." ++ subject ++ rest
  where
    -- Operators may follow the name directly, as in `text==2.1.2`.
    isSubjectChar character = isAlphaNum character || character `elem` "-.:"

insertField :: String -> String -> [(String, String)] -> [(String, String)]
insertField name value fields = (name, value) : filter ((/= name) . fst) fields
