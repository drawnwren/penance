-- | Which modules' code can the splices of a component run?
--
-- GHC only runs what a splice names, so this reads the names in a component's
-- splices and finds the modules they can come from. It does not parse Haskell:
-- where the text leaves a doubt, it counts a module as run, or gives up. The
-- one thing it can miss is an orphan instance that a splice needs without
-- naming anything from its module. That fails to compile, it is never stale.
module Penance.Splices
  ( SourceModule (..)
  , splicedModules
  )
where

import Control.Monad (guard)
import qualified Data.ByteString as BS
import qualified Data.ByteString.Char8 as Char8
import Data.Char (isAlpha, isAlphaNum, isDigit, isLower, isSpace, isSymbol, isPunctuation, isUpper, toLower)
import Data.List (intercalate, isPrefixOf)
import qualified Data.Map.Lazy as Map
import qualified Data.Set as Set
import Penance.Utf8 (decodeUtf8)
import System.FilePath (takeExtension)

data SourceModule = SourceModule
  { sourcePath :: FilePath
  , sourceBytes :: BS.ByteString
  , -- | The language extensions its component and its own pragmas turn on.
    sourceExtensions :: [String]
  , -- | Whether it can contain splices.
    sourceSplices :: Bool
  }

-- | The modules whose code the splices in the first group can run, out of both
-- groups: a component's own modules, and those of the local libraries it uses.
-- What an own module imports is included, as running it can run that too.
-- Nothing if that is unclear.
splicedModules :: Map.Map String SourceModule -> Map.Map String SourceModule -> Maybe (Set.Set String)
splicedModules own others = do
  roots <- Set.unions <$> traverse (moduleRoots local . snd) splicing
  closeOver Set.empty (Set.toList roots)
  where
    splicing = [entry | entry@(_, source) <- Map.toList own, sourceSplices source]
    local = Map.map parseSource (Map.union own others)
    closeOver seen [] = Just seen
    closeOver seen (name : rest)
      | name `Set.member` seen = closeOver seen rest
      | name `Map.member` own = do
          parsed <- Map.findWithDefault Nothing name local
          closeOver (Set.insert name seen) ([target | target <- importedModules parsed, target `Map.member` local] ++ rest)
      | otherwise = closeOver (Set.insert name seen) rest

    moduleRoots modules source = do
      parsed <- parseSource source
      names <- spliceNames parsed
      pure (Set.fromList (concatMap (providers modules parsed) (Set.toList names)))

-- | The local modules that a name in a splice can come from.
providers :: Map.Map String (Maybe Parsed) -> Parsed -> Name -> [String]
providers modules parsed (Name qualifier name)
  | null qualifier && usesPrelude && name `Set.member` preludeNames = []
  -- GHC rejects a name with two meanings, so no other import has another one. A
  -- type and a constructor can share a name, though.
  | not (null listed) && not (any isUpper (take 1 name)) = localOf listed
  | not (null found) = found
  -- A name that no local module spells out may come from one that has splices.
  | all ((`Map.member` modules) . importModule) open = localOf (filter (hasSplices . importModule) open)
  | otherwise = []
  where
    listed = [item | item <- candidates, lists item == Just True]
    open = [item | item <- candidates, lists item == Nothing]
    found = localOf (listed ++ filter (mayExport . importModule) open)
    hasSplices target = maybe False (maybe True parsedNaked) (Map.lookup target modules)
    candidates = filter inScope (parsedImports parsed)
    inScope item
      | null qualifier = not (importQualified item)
      | otherwise = qualifier `elem` (if null (importAlias item) then [importModule item] else [importAlias item, importModule item])
    lists item =
      case importNames item of
        Everything -> Nothing
        Hiding _ -> Nothing
        Only names wildcard
          | name `Set.member` names -> Just True
          | wildcard -> Nothing
          | otherwise -> Just False
    localOf items = [importModule item | item <- items, importModule item `Map.member` modules]
    mayExport target = exports modules Set.empty [target] name
    usesPrelude = not (parsedNoPrelude parsed) && "Prelude" `notElem` importedModules parsed

-- | Whether any of these modules, or the local ones they re-export, may export
-- a name.
exports :: Map.Map String (Maybe Parsed) -> Set.Set String -> [String] -> String -> Bool
exports _ _ [] _ = False
exports modules seen (target : rest) name
  | target `Set.member` seen = exports modules seen rest name
  | otherwise =
      case Map.lookup target modules of
        Nothing -> continue []
        Just Nothing -> True
        Just (Just parsed)
          | parsedMacros parsed -> True
          | otherwise ->
              case parsedExports parsed of
                Nothing -> name `Set.member` parsedDefines parsed || continue []
                Just (names, reexports)
                  | name `Set.member` names -> True
                  | reexports -> name `Set.member` parsedDefines parsed || continue (importedModules parsed)
                  | otherwise -> continue []
  where
    continue more = exports modules (Set.insert target seen) (more ++ rest) name

data Name = Name String String
  deriving (Eq, Ord, Show)

data ImportNames
  = Everything
  | Hiding (Set.Set String)
  | -- | The names, and whether an item ends in @(..)@.
    Only (Set.Set String) Bool

data Import = Import
  { importModule :: String
  , importQualified :: Bool
  , importAlias :: String
  , importNames :: ImportNames
  }

data Parsed = Parsed
  { parsedImports :: [Import]
  , -- | The names in the export list, and whether it exports more than it names.
    parsedExports :: Maybe (Set.Set String, Bool)
  , -- | What the module defines, and perhaps more.
    parsedDefines :: Set.Set String
  , -- | Nothing if a splice may hide in a part that this does not understand.
    spliceNames :: Maybe (Set.Set Name)
  , -- | Whether it has top-level splices, which can define anything.
    parsedNaked :: Bool
  , parsedNoPrelude :: Bool
  , -- | Whether macros can make up names.
    parsedMacros :: Bool
  }

importedModules :: Parsed -> [String]
importedModules = map importModule . parsedImports

parseSource :: SourceModule -> Maybe Parsed
parseSource source
  -- Preprocessors decide what these mean.
  | takeExtension (sourcePath source) /= ".hs" = Nothing
  | otherwise = do
      text <- either (const Nothing) Just (decodeUtf8 (BS.unpack (sourceBytes source)))
      tokens <- lexer ("QuasiQuotes" `elem` sourceExtensions source) text
      -- A pragma can stand between any two declarations.
      (exported, body) <- moduleHeader (declarations [token | token <- tokens, not (isAnnotation (tokenKind token))])
      let (importChunks, chunks) = span ((== [Word' "import"]) . map tokenKind . take 1) body
      -- One of these further on means that the text was not split correctly.
      guard (and [kind `notElem` [Word' "import", Word' "module"] || foreignImport chunk | chunk <- map (map tokenKind) chunks, kind <- chunk])
      imports <- traverse importDeclaration importChunks
      let annotations = [name | Annotation inner <- map tokenKind tokens, name <- namesIn inner]
          naked = filter isNakedSplice chunks
          macros = any (`isDirective` text) (filter mentions ["define", "include"])
      pure
        Parsed
          { parsedImports = imports
          , parsedExports = exported
          , parsedDefines = Set.fromList (concatMap defines chunks)
          , spliceNames =
              if macros || any mentions ["-pgm", "-fplugin", "-optF"]
                then Nothing
                else Just (Set.fromList (annotations ++ concatMap namesIn naked ++ inlineSplices tokens))
          , parsedNaked = not (null naked)
          , parsedNoPrelude = any (`elem` sourceExtensions source) ["NoImplicitPrelude", "RebindableSyntax"]
          , parsedMacros = macros
          }
  where
    isAnnotation (Annotation _) = True
    isAnnotation _ = False
    foreignImport chunk = take 2 chunk == [Word' "foreign", Word' "import"]
    -- Searching bytes is much quicker than searching text.
    mentions word = not (BS.null (snd (BS.breakSubstring (Char8.pack word) (sourceBytes source))))
    isDirective word text =
      or [word `isPrefixOf` dropWhile isSpace rest | '#' : rest <- map (dropWhile isSpace) (lines text)]

-- * Declarations

-- | Splits a file at the tokens in its first column. That finds the top-level
-- declarations unless the module's body is indented or in braces, which
-- 'moduleHeader' notices.
declarations :: [Token] -> [[Token]]
declarations [] = []
declarations (token : rest) = (token : continued) : declarations more
  where
    (continued, more) = break ((== 0) . tokenColumn) rest

-- | The export list, and the declarations after the header.
moduleHeader :: [[Token]] -> Maybe (Maybe (Set.Set String, Bool), [[Token]])
moduleHeader chunks =
  case chunks of
    ((first : _) : _) | tokenColumn first /= 0 -> Nothing
    (first : _) | map tokenKind (take 1 first) == [Word' "module"] -> do
      -- An export list can close in the first column.
      (header, rest) <- throughWhere [] chunks
      let list = drop 1 (dropWhile (/= Special '(') (map tokenKind header))
      pure (if Special '(' `elem` map tokenKind header then Just (exportList (init list)) else Nothing, rest)
    (first : _) : _ | tokenKind first == Special '{' -> Nothing
    _ -> Just (Just (Set.singleton "main", False), chunks)
  where
    throughWhere _ [] = Nothing
    throughWhere before (chunk : rest) =
      case break ((== Word' "where") . tokenKind) chunk of
        (start, [_]) -> Just (before ++ start, rest)
        (_, _ : _) -> Nothing
        (start, []) -> throughWhere (before ++ start) rest
    exportList kinds =
      ( Set.fromList (concatMap baseName kinds)
      , any (`elem` [Word' "module", Symbol' "" ".."]) kinds
      )

baseName :: Kind -> [String]
baseName kind =
  case kind of
    Identifier _ name -> [name]
    Symbol' _ name -> [name]
    -- Words that are only reserved in some places.
    Word' name -> [name]
    _ -> []

importDeclaration :: [Token] -> Maybe Import
importDeclaration tokens = do
  let (before, rest) = break isModuleName (drop 1 (map tokenKind tokens))
  (name, afterName) <-
    case rest of
      Identifier qualifier name : more -> Just (joined qualifier name, more)
      _ -> Nothing
  let (options, list) = break (== Special '(') afterName
      alias = case dropWhile (/= Identifier "" "as") options of
        _ : Identifier qualifier value : _ -> joined qualifier value
        _ -> ""
      names = Set.fromList (concatMap baseName list)
  pure
    Import
      { importModule = name
      , importQualified = Identifier "" "qualified" `elem` (before ++ options)
      , importAlias = alias
      , importNames =
          if null list
            then Everything
            else
              if Identifier "" "hiding" `elem` options
                then Hiding names
                else Only names (Symbol' "" ".." `elem` list)
      }
  where
    isModuleName (Identifier _ (ch : _)) = isUpper ch
    isModuleName _ = False
    joined qualifier name = if null qualifier then name else qualifier ++ "." ++ name

-- | The names a top-level declaration may bring into scope. For a binding that
-- is its left side, for the others every name in it.
defines :: [Token] -> [String]
defines chunk
  | isDeclaration = concatMap baseName kinds
  -- An expression.
  | length left == length chunk = []
  | otherwise = concatMap (baseName . tokenKind) left
  where
    kinds = map tokenKind chunk
    left = leftSide chunk
    isDeclaration =
      case kinds of
        Word' _ : _ -> True
        Identifier "" word : _ -> word `elem` ["pattern", "type", "role"]
        _ -> False

-- | The tokens before the first @=@, @|@ or @::@ outside brackets.
leftSide :: [Token] -> [Token]
leftSide = go (0 :: Int)
  where
    go _ [] = []
    go depth (token : rest)
      | depth == 0 && tokenKind token `elem` [Reserved "=", Reserved "|", Reserved "::"] = []
      | otherwise = token : go (depth + nesting (tokenKind token)) rest

nesting :: Kind -> Int
nesting kind =
  case kind of
    Special ch | ch `elem` "([{" -> 1
    Special ch | ch `elem` ")]}" -> -1
    _ -> 0

-- | Whether a top-level declaration is an expression that makes declarations. A
-- binding has a plain left side; anything else counts as an expression.
isNakedSplice :: [Token] -> Bool
isNakedSplice chunk =
  case map tokenKind chunk of
    Word' word : _ | word `elem` declarationWords -> False
    Identifier "" "pattern" : Identifier _ (ch : _) : _ | isUpper ch -> False
    _ ->
      let left = leftSide chunk
       in length left == length chunk || any (isExpression . tokenKind) left
  where
    declarationWords =
      ["import", "data", "type", "newtype", "class", "instance", "deriving", "infix", "infixl", "infixr", "foreign", "default", "module"]
    isExpression kind =
      case kind of
        Word' word -> word `elem` ["let", "do", "if", "case", "of", "in", "where"]
        Reserved word -> word `elem` ["\\", "<-", "->"]
        Symbol' _ word -> word `elem` ["$", "$$", "<$>", ">>=", "=<<"]
        Quoted -> True
        _ -> False

-- | The names in @$x@, @$(...)@, @$$x@, @$$(...)@ and @[quoter|...|]@.
inlineSplices :: [Token] -> [Name]
inlineSplices tokens =
  case tokens of
    Token {tokenKind = QuasiQuote qualifier name} : rest -> Name qualifier name : inlineSplices rest
    Token {tokenAttached = True, tokenKind = Symbol' "" sigil} : rest@(next : after)
      | sigil `elem` ["$", "$$"] ->
          case tokenKind next of
            Special '(' -> namesIn (bracketed 1 after) ++ inlineSplices rest
            _ -> namesIn [next] ++ inlineSplices rest
    _ : rest -> inlineSplices rest
    [] -> []
  where
    bracketed :: Int -> [Token] -> [Token]
    bracketed _ [] = []
    bracketed depth (token : rest)
      | depth + nesting (tokenKind token) == 0 = []
      | otherwise = token : bracketed (depth + nesting (tokenKind token)) rest

namesIn :: [Token] -> [Name]
namesIn tokens = concatMap (named . tokenKind) tokens
  where
    named kind =
      case kind of
        Identifier qualifier name -> [Name qualifier name]
        Symbol' qualifier name -> [Name qualifier name]
        QuasiQuote qualifier name -> [Name qualifier name]
        _ -> []

-- * Tokens

data Token = Token
  { tokenColumn :: Int
  , -- | Whether the next token follows without a space.
    tokenAttached :: Bool
  , tokenKind :: Kind
  }

data Kind
  = -- | Qualifier and name.
    Identifier String String
  | Symbol' String String
  | -- | A reserved word.
    Word' String
  | -- | Reserved punctuation such as @=@.
    Reserved String
  | -- | Brackets, commas, semicolons and backquotes.
    Special Char
  | -- | @'name@ or @''Type@: only a name, which a splice does not run.
    Quoted
  | Literal
  | QuasiQuote String String
  | -- | An @ANN@ pragma, whose expression GHC runs.
    Annotation [Token]

instance Eq Kind where
  left == right =
    case (left, right) of
      (Identifier a b, Identifier c d) -> (a, b) == (c, d)
      (Symbol' a b, Symbol' c d) -> (a, b) == (c, d)
      (Word' a, Word' b) -> a == b
      (Reserved a, Reserved b) -> a == b
      (Special a, Special b) -> a == b
      _ -> False

-- | Nothing if a comment, string or quotation does not end.
lexer :: Bool -> String -> Maybe [Token]
lexer quotes = go 0
  where
    go :: Int -> String -> Maybe [Token]
    go column input =
      case input of
        [] -> Just []
        '\n' : rest -> go 0 rest
        '#' : rest | column == 0 && not ("-}" `isPrefixOf` rest) -> skip (length (directive input)) []
        ch : _ | isSpace ch -> skip 1 []
        '{' : '-' : '#' : rest
          | map toLower (takeWhile isAlpha (dropWhile isSpace rest)) == "ann" -> do
              size <- blockComment input
              let body = drop 3 (dropWhile isSpace (take (size - 6) rest))
              inner <- lexer quotes body
              skip size [Annotation inner]
        '{' : '-' : _ -> blockComment input >>= \size -> skip size []
        '-' : '-' : _
          | not (isSymbolChar' (dropWhile (== '-') input)) -> skip (length (takeWhile (/= '\n') input)) []
        '"' : '"' : '"' : rest -> multiline rest >>= \size -> skip (size + 3) [Literal]
        '"' : rest -> string rest >>= \size -> skip (size + 1) [Literal]
        '\'' : rest -> quote rest
        '[' : rest | quotes, Just (size, kind) <- quasiQuote rest -> size >>= \count -> skip (count + 1) [kind]
        ch : _
          | isDigit ch -> skip (length (number input)) [Literal]
          | isNameStart ch -> let (size, kind) = lexName input in skip size [kind]
          | isSymbolChar ch -> let symbol = takeWhile isSymbolChar input in skip (length symbol) [operator "" symbol]
          | otherwise -> skip 1 [Special ch]
      where
        skip size kinds = do
          let (consumed, rest) = splitAt size input
              column' = if '\n' `notElem` consumed then column + size else length (takeWhile (/= '\n') (reverse consumed))
              attached = case rest of
                next : _ -> not (isSpace next)
                [] -> False
          tokens <- go column' rest
          pure ([Token column attached kind | kind <- kinds] ++ tokens)
        -- A character, or the name of a function or type.
        quote rest =
          case rest of
            '\\' : _ : more -> skip (length (takeWhile (/= '\'') more) + 4) [Literal]
            _ : '\'' : _ | take 1 rest /= "'" -> skip 3 [Literal]
            _ ->
              let start = dropWhile (== '\'') rest
                  ticks = 1 + length rest - length start
                  size = case start of
                    ch : _ | isNameStart ch -> fst (lexName start)
                    _ -> 0
               in skip (ticks + size) [Quoted]

    directive input =
      let (first, rest) = break (== '\n') input
       in if take 1 (reverse first) == "\\" then first ++ take 1 rest ++ directive (drop 1 rest) else first
    isSymbolChar' (ch : _) = isSymbolChar ch
    isSymbolChar' [] = False

-- | How many characters a block comment takes. They nest.
blockComment :: String -> Maybe Int
blockComment = go (0 :: Int) 0
  where
    go depth size input =
      case input of
        '{' : '-' : rest -> next (depth + 1) (size + 2) rest
        '-' : '}' : rest
          | depth == 1 -> Just (size + 2)
          | otherwise -> next (depth - 1) (size + 2) rest
        _ : rest -> next depth (size + 1) rest
        [] -> Nothing
    next depth size rest = size `seq` go depth size rest

string :: String -> Maybe Int
string = go 0
  where
    go :: Int -> String -> Maybe Int
    go size input =
      case input of
        '"' : _ -> Just (size + 1)
        '\\' : ch : rest
          | isSpace ch ->
              let gap = length (takeWhile isSpace (ch : rest))
               in go (size + gap + 2) (drop (gap + 1) (ch : rest))
          | otherwise -> go (size + 2) rest
        '\n' : _ -> Nothing
        _ : rest -> go (size + 1) rest
        [] -> Nothing

multiline :: String -> Maybe Int
multiline = go 0
  where
    go :: Int -> String -> Maybe Int
    go size input =
      case input of
        '"' : '"' : '"' : _ -> Just (size + 3)
        '\\' : _ : rest -> go (size + 2) rest
        _ : rest -> go (size + 1) rest
        [] -> Nothing

-- | A quasi-quotation, given what follows its opening bracket: its length, and
-- what it runs. GHC's own quotations have code inside, so those are only seen as
-- a bracket.
quasiQuote :: String -> Maybe (Maybe Int, Kind)
quasiQuote input
  | not (any isNameStart (take 1 input)) = Nothing
  | otherwise =
      case (lexName input, drop (fst (lexName input)) input) of
        ((size, Identifier qualifier quoter), '|' : body)
          | quoter `notElem` ["e", "d", "t", "p"] && any isLower' (take 1 quoter) ->
              Just ((+ (size + 1)) <$> closing 0 body, QuasiQuote qualifier quoter)
        _ -> Nothing
  where
    isLower' ch = isLower ch || ch == '_'
    closing :: Int -> String -> Maybe Int
    closing size text =
      case text of
        '|' : ']' : _ -> Just (size + 2)
        _ : rest -> closing (size + 1) rest
        [] -> Nothing

number :: String -> String
number = takeWhile (\ch -> isAlphaNum ch || ch == '_')

-- | A name with its qualifier, and its length.
lexName :: String -> (Int, Kind)
lexName = go []
  where
    go qualifiers input =
      let part = takeWhile isNameChar input
          hashes = takeWhile (== '#') (drop (length part) input)
          after = drop (length part) input
          prefix = intercalate "." (reverse qualifiers)
          before = sum (map ((+ 1) . length) qualifiers)
       in case after of
            '.' : next : _
              | any isUpper (take 1 part) && isNameStart next -> go (part : qualifiers) (drop 1 after)
              | any isUpper (take 1 part) && isSymbolChar next ->
                  let symbol = takeWhile isSymbolChar (drop 1 after)
                   in (before + length part + 1 + length symbol, operator (intercalate "." (reverse (part : qualifiers))) symbol)
            _ -> (before + length part + length hashes, classify prefix (part ++ hashes))
    classify prefix word
      | null prefix && word `Set.member` reservedWords = Word' word
      | otherwise = Identifier prefix word

operator :: String -> String -> Kind
operator qualifier symbol
  | null qualifier && symbol `elem` ["=", "|", "::", "\\", "<-", "->", "=>", "@", "~", ":", "∷", "→", "←", "⇒"] =
      Reserved (maybe symbol id (lookup symbol [("∷", "::"), ("→", "->"), ("←", "<-"), ("⇒", "=>")]))
  | otherwise = Symbol' qualifier symbol

isNameStart, isNameChar, isSymbolChar :: Char -> Bool
isNameStart ch = isAlpha ch || ch == '_'
isNameChar ch = isAlphaNum ch || ch == '_' || ch == '\''
isSymbolChar ch
  | ch < '\x80' = ch `elem` "!#$%&*+./<=>?@\\^|-~:"
  | otherwise = isSymbol ch || isPunctuation ch

reservedWords :: Set.Set String
reservedWords =
  Set.fromList
    [ "case", "class", "data", "default", "deriving", "do", "else", "foreign", "if", "import", "in", "infix", "infixl"
    , "infixr", "instance", "let", "module", "newtype", "of", "then", "type", "where", "_"
    ]

-- | Common names from the Prelude. One that is missing here only costs
-- precision. A local constructor may have the name of a type, so none are here.
preludeNames :: Set.Set String
preludeNames =
  Set.fromList $
    words
      "$ $! . ++ && || == /= < <= > >= + - * / ^ ^^ ** <> <$> <$ <*> *> <* >>= >> =<< !! \
      \all and any appendFile break concat concatMap const curry cycle div divMod dropWhile drop either elem \
      \error errorWithoutStackTrace even fail filter flip fmap foldMap foldl foldl' foldr foldr1 foldl1 fromEnum fromIntegral fromInteger fst \
      \gcd getContents getLine head id init interact ioError iterate last lcm length lines lookup map mapM mapM_ \
      \mappend mapM max maxBound maximum maybe mconcat mempty min minBound minimum mod negate not notElem null odd or \
      \otherwise pred print product pure putStr putStrLn quot quotRem read readFile readIO readLn realToFrac rem \
      \repeat replicate return reverse scanl scanr seq sequence sequenceA sequence_ show showString shows snd \
      \span splitAt subtract succ sum tail take takeWhile toEnum toInteger traverse truncate uncurry undefined \
      \unlines until unwords unzip userError words writeFile zip zip3 zipWith zipWith3 \
      \True False Just Nothing Left Right LT EQ GT"
