module Penance.CabalProject
  ( CabalProject (..)
  , parseCabalProject
  , qualifyConstraintForAllScopes
  )
where

import Data.Char (isAlphaNum, toLower)
import Penance.BoundRelaxation (AllowNewer, parseAllowNewer)
import Penance.CabalLex
  ( LogicalLine (..)
  , collectContinuation
  , logicalLines
  , splitField
  , trimCommas
  )
import Penance.List (sortNub, trim)

-- | The settings of a `cabal.project` that Penance has to know.
data CabalProject = CabalProject
  { projectPackages :: [FilePath]
  , projectOptionalPackages :: [FilePath]
  , projectIndexState :: Maybe String
  , projectConstraints :: [String]
  , projectAllowNewer :: [AllowNewer]
  , -- | Settings that change what Cabal builds, and that Penance does not apply.
    projectNotApplied :: [String]
  }
  deriving (Eq, Show)

parseCabalProject :: String -> Either String CabalProject
parseCabalProject = fmap normal . go (CabalProject [] [] Nothing [] [] []) . logicalLines
  where
    normal project =
      project
        { projectPackages = sortNub (projectPackages project)
        , projectOptionalPackages = sortNub (projectOptionalPackages project)
        , projectConstraints = sortNub (projectConstraints project)
        , projectAllowNewer = sortNub (projectAllowNewer project)
        , projectNotApplied = sortNub (projectNotApplied project)
        }
    go project [] = Right project
    go project (line : rest)
      | logicalIndent line /= 0 = Left (atLine line ++ "expected `key: value`, got `" ++ logicalText line ++ "`")
      | Just ignored <- sectionSettings (logicalText line) =
          let (body, remaining) = span ((> 0) . logicalIndent) rest
           in go project {projectNotApplied = concatMap ignored (fieldsOf body) ++ projectNotApplied project} remaining
      | otherwise = do
          (name, firstValue) <- splitField "cabal.project" line
          let (value, remaining) = collectContinuation (logicalIndent line) firstValue rest
          changed <- setField line rest project (map toLower name) value
          go changed remaining

    setField line rest project name value =
      case name of
        "packages" -> Right project {projectPackages = splitPackageWords value ++ projectPackages project}
        "optional-packages" -> Right project {projectOptionalPackages = splitPackageWords value ++ projectOptionalPackages project}
        "index-state" -> Right project {projectIndexState = Just value}
        "constraints" -> Right project {projectConstraints = splitConstraintValues value ++ projectConstraints project}
        "allow-newer" -> do
          entries <- traverse (relaxation (line : rest)) (relaxationValues value)
          Right project {projectAllowNewer = entries ++ projectAllowNewer project}
        "allow-older"
          | null (relaxationValues value) -> Right project
          | otherwise -> Left (atLine line ++ "allow-older is not supported; locked builds keep lower bounds")
        "optimization" -> Right project {projectNotApplied = name : projectNotApplied project}
        _
          -- Penance decides these itself, or they only tell Cabal how to work.
          | name `elem` ["with-compiler", "remote-repo-cache", "jobs", "tests", "benchmarks"] -> Right project
          | otherwise -> Left (atLine line ++ "unsupported construct `" ++ name ++ "`")

    -- The names of the fields in a section.
    fieldsOf [] = []
    fieldsOf (line : rest) =
      map toLower (trim (takeWhile (/= ':') (logicalText line)))
        : fieldsOf (dropWhile ((> logicalIndent line) . logicalIndent) rest)

-- | For a section such as @package foo@, which has no colon: the settings in it
-- that Penance does not apply, for each of its fields.
sectionSettings :: String -> Maybe (String -> [String])
sectionSettings text =
  case words (map toLower text) of
    -- The solver reads the flags.
    ["package", name] | ':' `notElem` name -> Just (\field -> [field ++ " of package " ++ name | field /= "flags"])
    ["repository", name] | ':' `notElem` name -> Just (const [])
    -- A plan with a package from there is an error of its own.
    ["source-repository-package"] -> Just (const [])
    ["program-options"] -> Just (: [])
    ["program-locations"] -> Just (const [])
    _ -> Nothing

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
