-- | The single interpretation of a local package's @.cabal@ file. `repent` runs
-- it natively and the Nix evaluator runs it in Wasm, so it does no IO itself.
module Penance.Component
  ( PackageLock (..)
  , LockComponentName (..)
  , LockComponent (..)
  , configurePackage
  , configureLibraries
  , parsePackage
  , componentsFromDescription
  , classifyLockComponent
  , componentDependencies
  , componentToolDependencies
  )
where

import qualified Data.ByteString as BS
import qualified Data.ByteString.Char8 as Char8
import Data.Foldable (toList)
import Data.List (intercalate, nub, sort)
import qualified Data.Map.Lazy as Map
import Data.Maybe (catMaybes)
import qualified Distribution.Compat.NonEmptySet as NonEmptySet
import Distribution.Compiler (AbiTag (NoAbiTag), unknownCompilerInfo)
import Distribution.Parsec.Error (showPError)
import Distribution.Fields.ParseResult (runParseResult)
import Distribution.PackageDescription
  ( Benchmark (..)
  , BenchmarkInterface (..)
  , BuildInfo (..)
  , Dependency (..)
  , Executable (..)
  , ForeignLib (..)
  , GenericPackageDescription
  , Library (..)
  , PackageDescription (..)
  , TestSuite (..)
  , TestSuiteInterface (..)
  , mkFlagAssignment
  , mkFlagName
  )
import Distribution.PackageDescription.Configuration (finalizePD)
import Distribution.PackageDescription.Parsec (parseGenericPackageDescription)
import Distribution.Parsec (simpleParsec)
import Distribution.Pretty (prettyShow)
import Distribution.System (Platform)
import Distribution.Types.ComponentRequestedSpec (ComponentRequestedSpec (..))
import Distribution.Types.LibraryName (LibraryName (..))
import Penance.ModulePlan (hasAnnPragma, languagePragmas, needsDbFullFor)
import Penance.Splices (SourceModule (..))
import Penance.Types (CompilerId, ComponentKind (..), renderCompilerId)
import System.FilePath (takeExtension, (</>))

data PackageLock = PackageLock
  { lockPackagePath :: FilePath
  , lockCabalFile :: FilePath
  , lockDescription :: PackageDescription
  , lockComponents :: [LockComponent]
  }

newtype LockComponentName = LockComponentName {renderLockComponentName :: String}
  deriving (Eq, Ord, Show)

data LockComponent = LockComponent
  { lockComponentName :: LockComponentName
  , lockComponentKind :: ComponentKind
  , lockComponentBuildInfo :: BuildInfo
  , lockComponentModules :: [String]
  , lockComponentSignatures :: [String]
  , lockComponentMain :: Maybe FilePath
  , lockComponentNeedsFullDb :: Bool
  , -- | Modules without a Haskell source, each with the file below the package
    -- that a preprocessor makes it from.
    lockComponentGenerated :: [(String, FilePath)]
  , -- | Modules for which there is no file at all.
    lockComponentMissing :: [String]
  , -- | The modules with a source.
    lockComponentSources :: Map.Map String SourceModule
  }

-- | Parse a package and resolve its conditionals exactly as the solver did: with
-- its flag assignment, platform, and compiler.
configurePackage :: CompilerId -> Platform -> [(String, Bool)] -> BS.ByteString -> Either String PackageDescription
configurePackage compiler platform flags cabalBytes =
  parsePackage cabalBytes >>= configureWith ComponentRequestedSpec {testsRequested = True, benchmarksRequested = True} compiler platform flags

-- | The same for a dependency, whose tests and benchmarks nobody builds.
configureLibraries :: CompilerId -> Platform -> [(String, Bool)] -> GenericPackageDescription -> Either String PackageDescription
configureLibraries =
  configureWith ComponentRequestedSpec {testsRequested = False, benchmarksRequested = False}

configureWith :: ComponentRequestedSpec -> CompilerId -> Platform -> [(String, Bool)] -> GenericPackageDescription -> Either String PackageDescription
configureWith requested compiler platform flags generic = do
  compilerId <-
    maybe (Left ("invalid compiler id " ++ renderCompilerId compiler)) Right (simpleParsec (renderCompilerId compiler))
  let assignment = mkFlagAssignment [(mkFlagName flag, enabled) | (flag, enabled) <- flags]
  case finalizePD assignment requested (const True) platform (unknownCompilerInfo compilerId NoAbiTag) [] generic of
    Left missing -> Left ("could not resolve conditionals; missing " ++ unwords (map prettyShow missing))
    Right (configured, _flags) -> Right configured

parsePackage :: BS.ByteString -> Either String GenericPackageDescription
parsePackage cabalBytes =
  case runParseResult (parseGenericPackageDescription cabalBytes) of
    (_warnings, Right value) -> Right value
    (_warnings, Left (_version, errors)) ->
      Left ("failed to parse: " ++ intercalate "; " [showPError "" err | err <- toList errors])

-- | Cabal merges `pkg` and `pkg:sublib` into one dependency; the lock names
-- each library on its own.
componentDependencies :: LockComponent -> [String]
componentDependencies component =
  sort
    [ prettyShow (Dependency name range (NonEmptySet.singleton library'))
    | Dependency name range libraries <- targetBuildDepends (lockComponentBuildInfo component)
    , library' <- NonEmptySet.toList libraries
    ]

componentToolDependencies :: LockComponent -> [String]
componentToolDependencies component =
  sort (map prettyShow (buildTools info) ++ map prettyShow (buildToolDepends info))
  where
    info = lockComponentBuildInfo component

componentsFromDescription :: PackageDescription -> [LockComponent]
componentsFromDescription desc =
  -- The plan has no units for components that are not buildable.
  filter (buildable . lockComponentBuildInfo) $
    maybe [] (\lib -> [libraryComponent (LockComponentName "lib") lib]) (library desc)
      ++ map subLibraryComponent (subLibraries desc)
      ++ map foreignLibraryComponent (foreignLibs desc)
      ++ map executableComponent (executables desc)
      ++ map testSuiteComponent (testSuites desc)
      ++ map benchmarkComponent (benchmarks desc)

libraryComponent :: LockComponentName -> Library -> LockComponent
libraryComponent name lib =
  let buildInfo' = libBuildInfo lib
   in LockComponent
        { lockComponentName = name
        , lockComponentKind = LibraryKind
        , lockComponentBuildInfo = buildInfo'
        , lockComponentModules = map prettyShow (exposedModules lib ++ otherModules buildInfo')
        , lockComponentSignatures = map prettyShow (signatures lib)
        , lockComponentMain = Nothing
        , lockComponentNeedsFullDb = False
        , lockComponentGenerated = []
        , lockComponentMissing = []
        , lockComponentSources = Map.empty
        }

subLibraryComponent :: Library -> LockComponent
subLibraryComponent lib = libraryComponent (libraryComponentName (libName lib)) lib

foreignLibraryComponent :: ForeignLib -> LockComponent
foreignLibraryComponent flib =
  let buildInfo' = foreignLibBuildInfo flib
   in LockComponent
        { lockComponentName = LockComponentName ("flib:" ++ prettyShow (foreignLibName flib))
        , lockComponentKind = ForeignLibraryKind
        , lockComponentBuildInfo = buildInfo'
        , lockComponentModules = map prettyShow (otherModules buildInfo')
        , lockComponentSignatures = []
        , lockComponentMain = Nothing
        , lockComponentNeedsFullDb = False
        , lockComponentGenerated = []
        , lockComponentMissing = []
        , lockComponentSources = Map.empty
        }

executableComponent :: Executable -> LockComponent
executableComponent exe =
  let buildInfo' = buildInfo exe
   in LockComponent
        { lockComponentName = LockComponentName ("exe:" ++ prettyShow (exeName exe))
        , lockComponentKind = ExecutableKind
        , lockComponentBuildInfo = buildInfo'
        , lockComponentModules = modulePath exe : map prettyShow (otherModules buildInfo')
        , lockComponentSignatures = []
        , lockComponentMain = Just (modulePath exe)
        , lockComponentNeedsFullDb = False
        , lockComponentGenerated = []
        , lockComponentMissing = []
        , lockComponentSources = Map.empty
        }

testSuiteComponent :: TestSuite -> LockComponent
testSuiteComponent test =
  let buildInfo' = testBuildInfo test
      mainPath = testSuiteMainPath test
   in LockComponent
        { lockComponentName = LockComponentName ("test:" ++ prettyShow (testName test))
        , lockComponentKind = TestSuiteKind
        , lockComponentBuildInfo = buildInfo'
        , lockComponentModules = maybe [] (: []) mainPath ++ map prettyShow (otherModules buildInfo')
        , lockComponentSignatures = []
        , lockComponentMain = mainPath
        , lockComponentNeedsFullDb = False
        , lockComponentGenerated = []
        , lockComponentMissing = []
        , lockComponentSources = Map.empty
        }

benchmarkComponent :: Benchmark -> LockComponent
benchmarkComponent bench =
  let buildInfo' = benchmarkBuildInfo bench
      mainPath = benchmarkMainPath bench
   in LockComponent
        { lockComponentName = LockComponentName ("bench:" ++ prettyShow (benchmarkName bench))
        , lockComponentKind = BenchmarkKind
        , lockComponentBuildInfo = buildInfo'
        , lockComponentModules = maybe [] (: []) mainPath ++ map prettyShow (otherModules buildInfo')
        , lockComponentSignatures = []
        , lockComponentMain = mainPath
        , lockComponentNeedsFullDb = False
        , lockComponentGenerated = []
        , lockComponentMissing = []
        , lockComponentSources = Map.empty
        }

libraryComponentName :: LibraryName -> LockComponentName
libraryComponentName libraryName =
  case libraryName of
    LMainLibName -> LockComponentName "lib"
    LSubLibName name -> LockComponentName ("lib:" ++ prettyShow name)

testSuiteMainPath :: TestSuite -> Maybe FilePath
testSuiteMainPath test =
  case testInterface test of
    TestSuiteExeV10 _ path -> Just path
    TestSuiteLibV09 _ moduleName -> Just (moduleNameToPath (prettyShow moduleName))
    TestSuiteUnsupported _ -> Nothing

benchmarkMainPath :: Benchmark -> Maybe FilePath
benchmarkMainPath bench =
  case benchmarkInterface bench of
    BenchmarkExeV10 _ path -> Just path
    BenchmarkUnsupported _ -> Nothing

moduleNameToPath :: String -> FilePath
moduleNameToPath = map (\ch -> if ch == '.' then '/' else ch) . (++ ".hs")

-- | Decide whether a component runs Template Haskell, and find the modules that
-- a preprocessor makes. The reader takes a path below the project root and
-- yields nothing for a missing file.
classifyLockComponent :: Monad m => (FilePath -> m (Maybe BS.ByteString)) -> FilePath -> LockComponent -> m LockComponent
classifyLockComponent readSource packagePath component = do
  found <- catMaybes <$> traverse findSource sources
  pure
    component
      { lockComponentNeedsFullDb =
          needsDbFullFor extensions False || or [sourceNeedsFullDb contents | (_, _, contents) <- found]
      , lockComponentGenerated =
          [(source, path) | (source, path, _) <- found, takeExtension path `elem` preprocessed]
      , lockComponentMissing = [source | source <- sources, source `notElem` [name | (name, _, _) <- found]]
      , lockComponentSources = Map.fromList [(name, sourceModule path contents) | (name, path, contents) <- found]
      }
  where
    info = lockComponentBuildInfo component
    extensions = map prettyShow (defaultExtensions info)
    sources = nub (lockComponentModules component ++ lockComponentSignatures component ++ maybe [] (: []) (lockComponentMain component))
    sourceDirs = if null (hsSourceDirs info) then ["."] else map prettyShow (hsSourceDirs info)
    sourceModule path contents =
      SourceModule
        { sourcePath = path
        , sourceBytes = contents
        , sourceExtensions = extensions ++ languagePragmas (pragmaText contents)
        , sourceSplices = needsDbFullFor extensions False || sourceNeedsFullDb contents
        }
    sourceNeedsFullDb contents =
      let pragmas = pragmaText contents
       in needsDbFullFor (languagePragmas pragmas) (hasAnnPragma pragmas)
    findSource source =
      firstExisting
        source
        [ below sourceDir (base ++ extension)
        | (base, variants) <- sourceVariants source
        , sourceDir <- sourceDirs
        , extension <- variants
        ]
    firstExisting _ [] = pure Nothing
    firstExisting source (path : rest) =
      readSource (below packagePath path) >>= maybe (firstExisting source rest) (\contents -> pure (Just (source, path, contents)))
    below "." path = path
    below directory path = directory </> path

-- | Only the pragmas of a source file; scanning whole files as String is slow.
pragmaText :: BS.ByteString -> String
pragmaText source =
  case BS.breakSubstring (Char8.pack "{-#") source of
    (_, rest)
      | BS.null rest -> ""
      | otherwise ->
          let (body, remaining) = BS.breakSubstring close rest
           in if BS.null remaining
                then ""
                else Char8.unpack body ++ "#-}" ++ pragmaText (BS.drop (BS.length close) remaining)
  where
    close = Char8.pack "#-}"

-- | Extensions to look for, in order. A preprocessor's input only counts if no
-- source directory has a Haskell file.
sourceVariants :: FilePath -> [(FilePath, [String])]
sourceVariants source
  | takeExtension source `elem` haskell = [(source, [""])]
  | otherwise = [(base, haskell), (base, preprocessed)]
  where
    haskell = [".hs", ".lhs", ".hsig"]
    base = map (\ch -> if ch == '.' then '/' else ch) source

preprocessed :: [String]
preprocessed = [".x", ".y", ".ly", ".hsc", ".chs"]
