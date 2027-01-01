-- | Runs every benchmark suite, and shows their results together.
module Main (main) where

import Control.Exception (IOException, displayException, finally, try)
import Control.Monad (filterM, forM, when)
import Data.List (intercalate, isPrefixOf, sort)
import Data.Maybe (fromMaybe)
import Penance.Bench.Common (Metric (..), formatColumns, maxTextWidth, nowMillis, readMetric, renderSeconds, timestamp)
import Penance.List (splitOn)
import Penance.Utf8.IO (readUtf8File, writeUtf8File)
import System.Directory
  ( createDirectoryIfMissing
  , doesDirectoryExist
  , getCurrentDirectory
  , getTemporaryDirectory
  , listDirectory
  , makeAbsolute
  , pathIsSymbolicLink
  , removePathForcibly
  )
import System.Environment (getArgs, getEnvironment, lookupEnv)
import System.Exit (ExitCode (..), die, exitFailure, exitSuccess)
import System.FilePath (takeExtension, (</>))
import System.IO (BufferMode (LineBuffering), IOMode (WriteMode), hFlush, hPutStrLn, hSetBuffering, stdout, withFile)
import System.Process (CreateProcess (env, std_err, std_in, std_out), StdStream (NoStream, UseHandle), createProcess, proc, showCommandForUser, waitForProcess)

data Options = Options
  { optSystem :: Maybe String
  , -- | Has the program of each suite in @bin@.
    optSuites :: Maybe FilePath
  , optHackagePackage :: Maybe String
  , optHackageIndexState :: Maybe String
  , optStackageResolver :: Maybe String
  , optStackagePackage :: String
  , optStackageDryRun :: Bool
  , optOutDir :: Maybe FilePath
  }

data Suite = Suite
  { -- | Also the name of its directory and its log.
    suiteName :: String
  , suiteProgram :: String
  , suiteArguments :: [String]
  , -- | The variable that says where to write.
    suiteOutVariable :: Maybe String
  , suiteEnvironment :: [(String, String)]
  }

data Result = Result
  { resultSuite :: Suite
  , resultExit :: ExitCode
  , resultWallMs :: Integer
  , resultCommand :: String
  , -- | The tables it wrote.
    resultMetrics :: [Metric]
  }

suites :: Options -> String -> String -> [Suite]
suites options hackagePackage resolver =
  [ -- The only speed gate. The matrix suites below prove that targets build;
    -- their repeats would be answered from the store.
    Suite "workflows" "bench-workflows" ["--require-penance-faster"] (Just "PENANCE_WORKFLOW_BENCH_OUT") []
  , Suite phases "bench-architecture-phases" ["--keep-going"] phaseOut [("PENANCE_PHASE_BENCH_RETAIN_PHASE", "M2-static-unit-bench")]
  , Suite reproducibility "bench-architecture-phases" ["--keep-going", "--rebuild", "--skip-phase", "M6-cross-aarch64", "--allow-haskell-nix-failures"] phaseOut []
  , Suite "architecture-functionality" "bench-architecture-functionality" ["--keep-going", "--allow-not-implemented"] phaseOut []
  , Suite "dynamic-probes" "bench-dynamic-probes" [] (Just "PENANCE_DYNAMIC_PROBES_OUT") []
  , Suite "rebuild-scenarios" "bench-rebuild-scenarios" ["--keep-going"] (Just "PENANCE_REBUILD_BENCH_OUT") []
  , Suite "surface-parity" "bench-surface-parity" [] Nothing []
  , Suite "hackage" "validate-hackage-package" (maybe [] (\state -> ["--index-state", state]) (optHackageIndexState options) ++ [hackagePackage]) (Just "PENANCE_HACKAGE_OUT_DIR") []
  , Suite "stackage" "bench-stackage-package" (["--resolver", resolver, "--package", optStackagePackage options] ++ ["--dry-run" | optStackageDryRun options]) (Just "PENANCE_STACKAGE_OUT_DIR") []
  ]
  where
    phaseOut = Just "PENANCE_PHASE_BENCH_OUT"

phases, reproducibility :: String
phases = "architecture-phases"
reproducibility = "architecture-rebuild"

main :: IO ()
main = do
  options <- defaultOptions >>= \defaults -> getArgs >>= parseArgs defaults
  let required name = maybe (die ("missing option " ++ name)) pure
  system <- required "--system" (optSystem options)
  programs <- required "--suites" (optSuites options)
  chosen <- suites options <$> required "--hackage-package" (optHackagePackage options) <*> required "--stackage-resolver" (optStackageResolver options)
  outDir <- maybe (defaultOutDir system) pure (optOutDir options) >>= makeAbsolute
  createDirectoryIfMissing True outDir
  hSetBuffering stdout LineBuffering
  putStrLn ("Penance benchmarks for " ++ system ++ ", output in " ++ outDir)
  -- The phases keep the compiler alive for the suite after them.
  let dropRoots = removeLinks (outDir </> phases)
  results <-
    forM chosen (\suite -> runSuite programs outDir suite <* when (suiteName suite == reproducibility) dropRoots)
      `finally` dropRoots
  let summary = renderSummary outDir results
  writeUtf8File (outDir </> "summary.txt") summary
  writeUtf8File (outDir </> "summary.tsv") . unlines . map (intercalate "\t") $
    ["suite", "status", "wall_ms", "log", "command"]
      : [ [suiteName (resultSuite result), status (resultExit result), show (resultWallMs result), logPath outDir (resultSuite result), resultCommand result]
        | result <- results
        ]
  putStr ('\n' : summary)
  if all ((== ExitSuccess) . resultExit) results then exitSuccess else exitFailure

defaultOptions :: IO Options
defaultOptions = do
  resolver <- lookupEnv "PENANCE_BENCH_STACKAGE_RESOLVER"
  stackagePackage <- lookupEnv "PENANCE_BENCH_STACKAGE_PACKAGE"
  hackagePackage <- lookupEnv "PENANCE_BENCH_HACKAGE_PACKAGE"
  indexState <- lookupEnv "PENANCE_BENCH_HACKAGE_INDEX_STATE"
  dryRun <- lookupEnv "PENANCE_BENCH_STACKAGE_DRY_RUN"
  outDir <- lookupEnv "PENANCE_BENCH_OUT_DIR"
  pure
    Options
      { optSystem = Nothing
      , optSuites = Nothing
      , optHackagePackage = hackagePackage
      , optHackageIndexState = indexState
      , optStackageResolver = resolver
      , optStackagePackage = fromMaybe "StateVar" stackagePackage
      , optStackageDryRun = maybe False (`elem` ["1", "true", "yes", "on"]) dryRun
      , optOutDir = outDir
      }

parseArgs :: Options -> [String] -> IO Options
parseArgs options arguments =
  case arguments of
    [] -> pure options
    "--system" : value : rest -> parseArgs options {optSystem = Just value} rest
    "--suites" : value : rest -> parseArgs options {optSuites = Just value} rest
    "--hackage-package" : value : rest -> parseArgs options {optHackagePackage = Just value} rest
    "--hackage-index-state" : value : rest -> parseArgs options {optHackageIndexState = Just value} rest
    "--stackage-resolver" : value : rest -> parseArgs options {optStackageResolver = Just value} rest
    "--stackage-package" : value : rest -> parseArgs options {optStackagePackage = value} rest
    "--stackage-dry-run" : rest -> parseArgs options {optStackageDryRun = True} rest
    "--out-dir" : value : rest -> parseArgs options {optOutDir = Just value} rest
    flag : _
      | flag `elem` ["-h", "--help"] -> putStr usage >> exitSuccess
      | otherwise -> die ("unknown option: " ++ flag ++ "\n\n" ++ usage)

usage :: String
usage =
  unlines
    [ "usage: penance-bench --system SYSTEM --suites DIR [options]"
    , ""
    , "  --suites DIR                  has the program of each suite in DIR/bin"
    , "  --hackage-package PACKAGE     default: PENANCE_BENCH_HACKAGE_PACKAGE"
    , "  --hackage-index-state STATE   default: validate-hackage-package default"
    , "  --stackage-resolver RESOLVER  default: PENANCE_BENCH_STACKAGE_RESOLVER"
    , "  --stackage-package PACKAGE    default: PENANCE_BENCH_STACKAGE_PACKAGE or StateVar"
    , "  --stackage-dry-run            use dry-run mode for the Stackage closure suite"
    , "  --out-dir DIR                 default: .penance/bench-results/bench/SYSTEM-TIMESTAMP"
    ]

defaultOutDir :: String -> IO FilePath
defaultOutDir system = do
  here <- getCurrentDirectory
  stamp <- timestamp
  temporary <- getTemporaryDirectory
  let parent = if "/nix/store/" `isPrefixOf` here then temporary </> "penance-bench-results" else ".penance" </> "bench-results" </> "bench"
  pure (parent </> system ++ "-" ++ stamp)

logPath :: FilePath -> Suite -> FilePath
logPath outDir suite = outDir </> suiteName suite ++ ".log"

runSuite :: FilePath -> FilePath -> Suite -> IO Result
runSuite programs outDir suite = do
  putStr (formatColumns [28] [suiteName suite] ++ " ... ") >> hFlush stdout
  inherited <- getEnvironment
  let directory = outDir </> suiteName suite
      program = programs </> "bin" </> suiteProgram suite
      variables = [(name, directory) | Just name <- [suiteOutVariable suite]] ++ suiteEnvironment suite
      command = unwords ([name ++ "=" ++ value | (name, value) <- variables] ++ [showCommandForUser program (suiteArguments suite)])
  start <- nowMillis
  exit <-
    withFile (logPath outDir suite) WriteMode $ \logHandle -> do
      hPutStrLn logHandle (command ++ "\n") >> hFlush logHandle
      started <-
        try . createProcess $
          (proc program (suiteArguments suite))
            { std_in = NoStream
            , std_out = UseHandle logHandle
            , std_err = UseHandle logHandle
            , env = Just (variables ++ filter ((`notElem` map fst variables) . fst) inherited)
            }
      case started of
        Left problem -> ExitFailure 127 <$ hPutStrLn logHandle (displayException (problem :: IOException))
        Right (_, _, _, process) -> waitForProcess process
  end <- nowMillis
  putStrLn (status exit ++ " " ++ renderSeconds (end - start))
  exists <- doesDirectoryExist directory
  tables <- if exists then filter ((== ".tsv") . takeExtension) <$> filesBelow directory else pure []
  metrics <- concat <$> traverse (fmap readTable . readUtf8File) tables
  pure Result {resultSuite = suite, resultExit = exit, resultWallMs = end - start, resultCommand = command, resultMetrics = metrics}
  where
    readTable contents =
      case map (splitOn '\t') (filter (not . null) (lines contents)) of
        header : rows -> map (readMetric header) rows
        [] -> []

status :: ExitCode -> String
status ExitSuccess = "PASS"
status (ExitFailure _) = "FAIL"

renderSummary :: FilePath -> [Result] -> String
renderSummary outDir results =
  unlines $
    formatColumns [28, 6, 10] ["SUITE", "STATUS", "WALL"]
      : [formatColumns [28, 6, 10] [suiteName (resultSuite result), status (resultExit result), renderSeconds (resultWallMs result)] | result <- results]
      ++ concat
        [ ["", suiteName (resultSuite result) ++ ":"]
            ++ table [[metricScenario metric, metricStatus metric, metricWall metric, metricCount metric] | metric <- resultMetrics result]
        | result <- results
        , not (null (resultMetrics result))
        ]
      ++ [ ""
         , case filter ((/= ExitSuccess) . resultExit) results of
             [] -> "PASS"
             failed -> "FAIL: see " ++ intercalate ", " (map (logPath outDir . resultSuite) failed)
         ]
  where
    table rows = map (("  " ++) . formatColumns [maxTextWidth 24 (map (concat . take 1) rows), 16, 10, 6]) (["SCENARIO", "STATUS", "WALL", "BUILT"] : rows)

-- | Files and links below a directory, without following the links.
filesBelow :: FilePath -> IO [FilePath]
filesBelow directory = do
  entries <- map (directory </>) . sort <$> listDirectory directory
  fmap concat . forM entries $ \entry -> do
    link <- pathIsSymbolicLink entry
    isDirectory <- doesDirectoryExist entry
    if isDirectory && not link then filesBelow entry else pure [entry]

removeLinks :: FilePath -> IO ()
removeLinks directory = do
  exists <- doesDirectoryExist directory
  links <- if exists then filesBelow directory >>= filterM pathIsSymbolicLink else pure []
  mapM_ removePathForcibly links
