-- | The single interpretation of a local package's @.cabal@ file. `repent` runs
-- it natively and the Nix evaluator runs it in Wasm, so it does no IO itself.
module Penance.Component
  ( PackageLock (..)
  , LockComponent (..)
  , Scan (..)
  , componentLabel
  , libraryLabel
  , configurePackage
  , configureLibraries
  , parsePackage
  , componentsFromDescription
  , moduleBase
  , scanComponent
  , componentDependencies
  , componentExtensions
  , componentFlags
  , componentForeignSources
  , componentLanguage
  , componentSourceDirs
  , componentToolDependencies
  , unsupportedFields
  )
where

import qualified Data.ByteString as BS
import Data.Foldable (toList)
import Data.List (intercalate, nub, sort)
import qualified Data.Map.Lazy as Map
import Data.Maybe (catMaybes, maybeToList)
import qualified Distribution.Compat.NonEmptySet as NonEmptySet
import Distribution.Compiler (AbiTag (NoAbiTag), CompilerFlavor (GHC), unknownCompilerInfo)
import Distribution.Parsec.Error (showPError)
import Distribution.Fields.ParseResult (runParseResult)
import Distribution.PackageDescription
  ( Benchmark (..)
  , BenchmarkInterface (..)
  , BuildInfo (..)
  , Dependency (..)
  , Executable (..)
  , GenericPackageDescription
  , Library (..)
  , PackageDescription (..)
  , TestSuite (..)
  , TestSuiteInterface (..)
  , hcOptions
  , hcSharedOptions
  , mkFlagAssignment
  , mkFlagName
  , pkgBuildableComponents
  , usedExtensions
  )
import Distribution.PackageDescription.Configuration (finalizePD)
import Distribution.PackageDescription.Parsec (parseGenericPackageDescription)
import Distribution.Parsec (simpleParsec)
import Distribution.Pretty (prettyShow)
import Distribution.System (Platform)
import Distribution.Types.Component (Component (..), componentBuildInfo, componentName)
import Distribution.Types.ComponentName (ComponentName (..))
import Distribution.Types.ComponentRequestedSpec (ComponentRequestedSpec (..))
import Distribution.Types.LibraryName (LibraryName)
import Penance.CompileTime (extensionsOf, runsCode, sourcePragmas)
import Penance.List (replace)
import Penance.Splices (SourceModule (..))
import Penance.Types (CompilerId, ComponentKind (..), renderCompilerId)
import System.FilePath (takeExtension, (</>))

-- | A local package. It is a @PackageLock ()@ as the `.cabal` file
-- declares it, and a @PackageLock Scan@ once the sources are read.
data PackageLock scan = PackageLock
  { lockPackagePath :: FilePath
  , lockCabalFile :: FilePath
  , lockDescription :: PackageDescription
  , lockComponents :: [LockComponent scan]
  }

data LockComponent scan = LockComponent
  { lockComponentName :: ComponentName
  , lockComponentKind :: ComponentKind
  , lockComponentBuildInfo :: BuildInfo
  , -- | The modules it lists, without that of its main file.
    lockComponentModules :: [String]
  , lockComponentSignatures :: [String]
  , lockComponentMain :: Maybe FilePath
  , lockComponentScan :: scan
  }

-- | What a component's source directories contain.
data Scan = Scan
  { -- | Whether GHC runs code of other modules while it compiles the component.
    scanRunsCode :: Bool
  , -- | Modules without a Haskell source, each with the file below the package
    -- that a preprocessor makes it from.
    scanGenerated :: [(String, FilePath)]
  , -- | Modules for which there is no file at all.
    scanMissing :: [String]
  , -- | The modules with a source.
    scanSources :: Map.Map String SourceModule
  }

-- | `lib`, `exe:NAME` and so on, as in `plan.json`, the lock and on Cabal's
-- command line.
componentLabel :: LockComponent scan -> String
componentLabel = prettyShow . lockComponentName

libraryLabel :: LibraryName -> String
libraryLabel = prettyShow . CLibName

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
componentDependencies :: LockComponent scan -> [String]
componentDependencies component =
  sort
    [ prettyShow (Dependency name range (NonEmptySet.singleton library'))
    | Dependency name range libraries <- targetBuildDepends (lockComponentBuildInfo component)
    , library' <- NonEmptySet.toList libraries
    ]

componentToolDependencies :: LockComponent scan -> [String]
componentToolDependencies component =
  sort (map prettyShow (buildTools info) ++ map prettyShow (buildToolDepends info))
  where
    info = lockComponentBuildInfo component

-- | The plan has no units for components that are not buildable.
componentsFromDescription :: PackageDescription -> [LockComponent ()]
componentsFromDescription = map declared . pkgBuildableComponents
  where
    declared component =
      let info = componentBuildInfo component
          base kind = LockComponent (componentName component) kind info (map prettyShow (otherModules info)) [] Nothing ()
       in case component of
            CLib library' ->
              (base LibraryKind)
                { lockComponentModules = map prettyShow (exposedModules library' ++ otherModules info)
                , lockComponentSignatures = map prettyShow (signatures library')
                }
            CFLib _ -> base ForeignLibraryKind
            CExe executable -> (base ExecutableKind) {lockComponentMain = Just (modulePath executable)}
            CTest suite -> (base TestSuiteKind) {lockComponentMain = testSuiteMain suite}
            CBench bench -> (base BenchmarkKind) {lockComponentMain = benchmarkMain bench}
    testSuiteMain suite =
      case testInterface suite of
        TestSuiteExeV10 _ path -> Just path
        TestSuiteLibV09 _ module' -> Just (moduleBase (prettyShow module') ++ ".hs")
        TestSuiteUnsupported _ -> Nothing
    benchmarkMain bench =
      case benchmarkInterface bench of
        BenchmarkExeV10 _ path -> Just path
        BenchmarkUnsupported _ -> Nothing

-- | @A.B.C@ as the path @A/B/C@.
moduleBase :: String -> FilePath
moduleBase = replace "." "/"

-- | Where to look for modules. The first directory that has one wins, so the
-- order matters.
componentSourceDirs :: BuildInfo -> [FilePath]
componentSourceDirs info = if null (hsSourceDirs info) then ["."] else map prettyShow (hsSourceDirs info)

componentLanguage :: BuildInfo -> String
componentLanguage = maybe "Haskell98" prettyShow . defaultLanguage

-- | The extensions that Cabal turns on, those of the old `extensions` field first.
-- GHC applies them in this order, and one can turn off what another turned on.
componentExtensions :: BuildInfo -> [String]
componentExtensions = map prettyShow . usedExtensions

-- | What GHC is told about the language of a component's sources.
componentFlags :: BuildInfo -> [String]
componentFlags info = map ("-X" ++) (componentLanguage info : componentExtensions info) ++ hcOptions GHC info

-- | The sources that GHC passes to another compiler. It tells them apart by their
-- file names.
componentForeignSources :: BuildInfo -> [FilePath]
componentForeignSources info =
  cSources info ++ cxxSources info ++ asmSources info ++ cmmSources info

-- | Fields that change what Cabal builds and that Penance cannot follow, each with
-- a test for its use. `TestMain` accounts for all the others.
unsupportedFields :: [(String, BuildInfo -> Bool)]
unsupportedFields =
  [ ("extra-bundled-libraries", not . null . extraBundledLibs)
  , ("extra-dynamic-library-flavours", not . null . extraDynLibFlavours)
  , ("extra-library-flavours", not . null . extraLibFlavours)
  , ("ghc-shared-options", not . null . hcSharedOptions GHC)
  , ("virtual-modules", not . null . virtualModules)
  ]

-- | Read a component's sources: which modules there are, and which of them run
-- code while they compile. The reader takes a path below the project root and
-- yields nothing for a missing file.
scanComponent :: Monad m => (FilePath -> m (Maybe BS.ByteString)) -> FilePath -> LockComponent () -> m (LockComponent Scan)
scanComponent readSource packagePath component = do
  found <- catMaybes <$> traverse findSource names
  let sources = Map.fromList [(name, sourceModule path contents) | (name, path, contents) <- found]
  pure
    component
      { lockComponentScan =
          Scan
            { scanRunsCode = runsCode flags mempty || any sourceSplices sources
            , scanGenerated = [(name, path) | (name, path, _) <- found, takeExtension path `elem` preprocessed]
            , scanMissing = filter (`Map.notMember` sources) names
            , scanSources = sources
            }
      }
  where
    info = lockComponentBuildInfo component
    flags = componentFlags info
    names = nub (maybeToList (lockComponentMain component) ++ lockComponentModules component ++ lockComponentSignatures component)
    sourceModule path contents =
      let pragmas = sourcePragmas contents
       in SourceModule
            { sourcePath = path
            , sourceBytes = contents
            , sourceExtensions = extensionsOf flags pragmas
            , sourceSplices = runsCode flags pragmas
            }
    findSource name =
      firstExisting
        name
        [ below sourceDir (base ++ extension)
        | (base, variants) <- sourceVariants name
        , sourceDir <- componentSourceDirs info
        , extension <- variants
        ]
    firstExisting _ [] = pure Nothing
    firstExisting name (path : rest) =
      readSource (below packagePath path) >>= maybe (firstExisting name rest) (\contents -> pure (Just (name, path, contents)))
    below "." path = path
    below directory path = directory </> path

-- | Extensions to look for, in order. A preprocessor's input only counts if no
-- source directory has a Haskell file.
sourceVariants :: FilePath -> [(FilePath, [String])]
sourceVariants source
  | takeExtension source `elem` haskell = [(source, [""])]
  | otherwise = [(base, haskell), (base, preprocessed)]
  where
    haskell = [".hs", ".lhs", ".hsig"]
    base = moduleBase source

preprocessed :: [String]
preprocessed = [".x", ".y", ".ly", ".hsc", ".chs"]
