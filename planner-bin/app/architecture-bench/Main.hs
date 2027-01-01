{-# LANGUAGE MultiWayIf #-}
-- | Builds the targets that a matrix names, with Penance and with haskell.nix,
-- and shows what they took.
module Main (main) where

import Control.Monad (foldM, forM_, unless, when)
import Control.Monad.Trans.Class (lift)
import Control.Monad.Trans.Except (except, runExceptT)
import Data.List (find, isInfixOf, isPrefixOf, isSuffixOf, nub, sort)
import Data.Maybe (fromMaybe, mapMaybe)
import Penance.Bench.Common
import Penance.Json (Json (..), parseJson, renderJson)
import qualified Penance.Json as Json
import Penance.Json.Decode (asObject, optionalString, requiredString)
import Penance.List (sortNub, trim)
import Penance.Types
  ( BenchmarkAction (..)
  , BenchmarkBackend (..)
  , BenchmarkStatus (..)
  , PenanceSchema (..)
  , PhaseStatus (..)
  , benchmarkStatusFromExit
  , benchmarkStatusSucceeded
  , parsePhaseStatus
  , renderBenchmarkAction
  , renderBenchmarkBackend
  , renderBenchmarkStatus
  , renderPhaseStatus
  )
import Penance.Utf8.IO (appendUtf8File)
import System.Directory (canonicalizePath, createDirectoryIfMissing, getCurrentDirectory, listDirectory, removePathForcibly)
import System.Environment (getArgs, lookupEnv)
import System.Exit (ExitCode (..), die, exitSuccess)
import System.FilePath (takeDirectory, takeFileName, (</>))
import System.IO (hPutStrLn, stderr)
import System.Process (proc, readCreateProcessWithExitCode)

data Options = Options
  { optBench :: BenchOptions
  , optFlake :: FilePath
  , optMatrix :: FilePath
  , optSkipPhases :: [String]
  , optRepeat :: Int
  , optRebuild :: Bool
  , optDryRun :: Bool
  , optAllowNotImplemented :: Bool
  , optAllowHaskellNixFailures :: Bool
  , optRetainPhase :: Maybe String
  }
  deriving (Eq, Show)

data Phase = Phase
  { phaseId :: String
  , phaseMilestone :: String
  , phaseTitle :: String
  , phaseTarget :: Target
  }
  deriving (Eq, Show)

-- | Attribute names of the flake's packages.
data Target
  = -- | The same with Penance and with haskell.nix.
    Comparison String String
  | -- | Something only Penance has.
    Proof String
  | -- | Why there is nothing to build yet.
    Failing String
  deriving (Eq, Show)

main :: IO ()
main = do
  options <- parseOptions =<< getArgs
  phases <- readMatrix ArchitecturePhaseMatrixSchemaV1 "phases" decodePhase (optMatrix options)
  if benchList (optBench options)
    then printPhaseList phases
    else do
      chosen <- filter ((`notElem` optSkipPhases options) . phaseId) <$> selectRows phaseId (benchOnly (optBench options)) phases
      when (null chosen) (die "no phases selected")
      runReport (optBench options) (report options) $ \system directory -> do
        createDirectoryIfMissing True (directory </> "results")
        foldM (runPhase options system directory) [] chosen

parseOptions :: [String] -> IO Options
parseOptions args = do
  here <- getCurrentDirectory
  flake <- lookupEnv "PENANCE_PHASE_BENCH_FLAKE"
  outDir <- lookupEnv "PENANCE_PHASE_BENCH_OUT"
  matrix <- lookupEnv "PENANCE_PHASE_BENCH_MATRIX"
  retainPhase <- lookupEnv "PENANCE_PHASE_BENCH_RETAIN_PHASE"
  bench <- defaultBenchOptions (fromMaybe (here </> ".penance" </> "bench-results" </> "architecture") outDir)
  go
    Options
      { optBench = bench
      , optFlake = fromMaybe ("path:" ++ here) flake
      , optMatrix = fromMaybe (here </> "tests" </> "architecture" </> "phase-matrix.json") matrix
      , optSkipPhases = []
      , optRepeat = 1
      , optRebuild = False
      , optDryRun = False
      , optAllowNotImplemented = False
      , optAllowHaskellNixFailures = False
      , optRetainPhase = retainPhase
      }
    args
  where
    go options arguments
      | Just (bench, rest) <- benchOption "--phase" (optBench options) arguments = go options {optBench = bench} rest
      | otherwise =
          case arguments of
            [] -> pure options
            "--flake" : value : rest -> go options {optFlake = value} rest
            "--matrix" : value : rest -> go options {optMatrix = value} rest
            "--skip-phase" : value : rest -> go options {optSkipPhases = value : optSkipPhases options} rest
            "--repeat" : value : rest ->
              case reads value of
                [(count, "")] | count > 0 -> go options {optRepeat = count} rest
                _ -> die "--repeat must be a positive integer"
            "--rebuild" : rest -> go options {optRebuild = True} rest
            "--dry-run" : rest -> go options {optDryRun = True} rest
            "--allow-not-implemented" : rest -> go options {optAllowNotImplemented = True} rest
            "--allow-haskell-nix-failures" : rest -> go options {optAllowHaskellNixFailures = True} rest
            flag : _
              | flag `elem` ["-h", "--help"] -> putStr usage >> exitSuccess
              | otherwise -> die ("unknown option: " ++ flag)

usage :: String
usage =
  unlines $
    [ "usage: penance-architecture-bench [options]"
    , ""
    , "Evaluates and builds the targets in a matrix. Each comparison has one for"
    , "Penance and an equivalent one for haskell.nix."
    , ""
    , "Options:"
    , "  --flake REF          flake to benchmark (default: current directory)"
    , "  --matrix PATH        phase matrix JSON"
    ]
      ++ benchOptionsUsage "--phase"
      ++ [ "  --skip-phase ID      exclude one phase; may be repeated"
         , "  --repeat N           repeat each measurement N times (default: 1);"
         , "                       repeats after the first are normally cached and are"
         , "                       marked so. Use bench-workflows to compare speed"
         , "  --rebuild            build the top-level derivation of each target again"
         , "                       and check that it is reproducible"
         , "  --dry-run            use nix build --dry-run instead of real builds"
         , "  --allow-not-implemented"
         , "                       report phases without targets but do not fail"
         , "  --allow-haskell-nix-failures"
         , "                       report haskell.nix targets that --rebuild finds not"
         , "                       reproducible but do not fail"
         ]

decodePhase :: Json -> Either String Phase
decodePhase value = do
  fields <- asObject "phase" value
  name <- requiredString "id" fields
  status <- requiredString "status" fields >>= parsePhaseStatus
  penance <- optionalString "penanceAttr" fields
  haskellNix <- optionalString "haskellNixAttr" fields
  failure <- optionalString "failure" fields
  target <-
    case (status, penance, haskellNix, failure) of
      (ComparisonPhase, Just ours, Just theirs, Nothing) -> Right (Comparison ours theirs)
      (ProofPhase, Just ours, Nothing, Nothing) -> Right (Proof ours)
      (FailingPhase, Nothing, Nothing, Just reason) -> Right (Failing reason)
      _ -> Left ("phase `" ++ name ++ "` does not have the fields of a " ++ renderPhaseStatus status ++ " phase")
  Phase name <$> requiredString "milestone" fields <*> requiredString "title" fields <*> pure target

printPhaseList :: [Phase] -> IO ()
printPhaseList phases = putStr (unlines (map line (["PHASE", "STATE", "PENANCE TARGET", "HASKELL.NIX TARGET", "TITLE"] : rows)))
  where
    rows = [phaseId phase : targetColumns (phaseTarget phase) ++ [phaseTitle phase] | phase <- phases]
    targetColumns target =
      case target of
        Comparison ours theirs -> ["comparison", ours, theirs]
        Proof ours -> ["proof", ours, "-"]
        Failing _ -> ["failing", "-", "-"]
    line row = formatColumns (widths ++ [maxTextWidth 0 [last row]]) row
    widths = [maxTextWidth 18 [row !! index | row <- rows] | index <- [0 .. 3]]

-- | Adds the rows of a phase, unless an earlier one ended the run.
runPhase :: Options -> String -> FilePath -> [Row] -> Phase -> IO [Row]
runPhase options system directory earlier phase
  | stops earlier = pure earlier
  | otherwise = do
      hPutStrLn stderr ("phase " ++ phaseId phase ++ " (" ++ phaseTitle phase ++ ")")
      rows <-
        case phaseTarget phase of
          Failing reason ->
            pure [(blankRow phase) {rowAction = ArchitectureFailureAction, rowStatus = BenchmarkNotImplemented, rowDetail = reason}]
          Proof ours -> measureAll [(PenanceBackend, ours)]
          Comparison ours theirs -> measureAll [(PenanceBackend, ours), (HaskellNixBackend, theirs)]
      if optRetainPhase options == Just (phaseId phase)
        then unless (optDryRun options) (retainCompilerInputs options links phase rows)
        else removeLinks
      pure (earlier ++ rows)
  where
    links = directory </> "results"
    stops rows = not (benchKeepGoing (optBench options)) && any (\row -> rowFailed row && not (allowedFailure options row)) rows
    measureAll targets =
      foldM
        (\rows (run, (backend, attr)) -> if stops rows then pure rows else (rows ++) <$> measure options system directory phase backend attr run)
        []
        [(run, target) | run <- [1 .. optRepeat options], target <- targets]
    removeLinks = do
      entries <- listDirectory links
      forM_ (filter ((sanitize (phaseId phase) ++ "-") `isPrefixOf`) entries) $ \entry ->
        removePathForcibly (links </> entry)

blankRow :: Phase -> Row
blankRow phase =
  Row
    { rowRunId = "r1"
    , rowId = phaseId phase
    , rowMilestone = phaseMilestone phase
    , rowTitle = phaseTitle phase
    , rowBackend = PhaseBackend
    , rowAttr = Nothing
    , rowAction = SkippedAction
    , rowStatus = BenchmarkUnsupported
    , rowWallMs = 0
    , rowDrvPath = Nothing
    , rowOutPath = Nothing
    , rowClosureNarSize = 0
    , rowBuilt = []
    , rowLogs = []
    , rowDetail = ""
    }

-- | Evaluates and builds one target.
measure :: Options -> String -> FilePath -> Phase -> BenchmarkBackend -> String -> Int -> IO [Row]
measure options system directory phase backend attr run = do
  evaluation <- nix "eval" ["eval", "--option", "eval-cache", "false", "--raw", optFlake options ++ "#packages." ++ system ++ "." ++ attr ++ ".drvPath"]
  let derivation = trim (commandOutput evaluation)
      evaluated =
        row
          { rowAction = EvalDrvPathAction
          , rowDrvPath = if succeeded evaluation then Just derivation else Nothing
          }
      build name extra = nix name (["build", derivation ++ "^out", "-L"] ++ extra)
  if not (succeeded evaluation)
    then pure [finish evaluated [evaluation]]
    else do
      results <-
        if
          | optDryRun options -> (: []) <$> build "build" ["--dry-run"]
          | optRebuild options -> do
              -- Later runs have the outputs already.
              first <- build "first-build" ["--out-link", link ++ "-first"]
              if succeeded first
                then (\again -> [first, again]) <$> rebuildAndCompare options (logPath "build") derivation (link ++ "-first") link
                else pure [first]
          | otherwise -> (: []) <$> build "build" ["--out-link", link]
      let realised = all succeeded results && not (optDryRun options)
          built = evaluated {rowAction = if optDryRun options then BuildDryRunAction else BuildAction}
      output <- if realised then Just <$> canonicalizePath link else pure Nothing
      size <- maybe (pure 0) (closureSize options) output
      pure
        [ finish evaluated [evaluation]
        , (finish built results)
            { rowOutPath = output
            , rowClosureNarSize = size
            , rowBuilt = if optDryRun options then [] else builtDerivations (commandErrors (last results))
            }
        ]
  where
    runName = unwords' [sanitize (phaseId phase), sanitize (renderBenchmarkBackend backend), sanitize attr, "r" ++ show run]
    unwords' = foldr1 (\word rest -> word ++ "-" ++ rest)
    link = directory </> "results" </> runName
    logPath name = directory </> "logs" </> runName ++ "-" ++ name ++ ".log"
    nix name = runCommand Nothing (logPath name) (benchNix (optBench options))
    row = (blankRow phase) {rowRunId = "r" ++ show run, rowBackend = backend, rowAttr = Just attr}
    -- Only the last command is what is measured.
    finish unfinished results =
      unfinished
        { rowStatus = benchmarkStatusFromExit (commandExit (last results))
        , rowWallMs = commandWallMs (last results)
        , rowLogs = map commandLog results
        , rowDetail = foldr1 (\text rest -> text ++ "; " ++ rest) (map commandText results)
        }

-- | Keeps the GHC of a phase alive for the suites that run after this one.
retainCompilerInputs :: Options -> FilePath -> Phase -> [Row] -> IO ()
retainCompilerInputs options links phase rows = do
  references <- concat <$> mapM (\drv -> lines <$> nixStore ["--query", "--references", drv]) (nub (mapMaybe rowDrvPath rows))
  let compilers = sortNub (filter isCompiler references)
  when (null compilers) $
    die ("retained phase has no direct GHC compiler derivation: " ++ phaseId phase)
  forM_ (zip [(1 :: Int) ..] compilers) $ \(index, compiler) ->
    nixStore ["--add-root", links </> "retained-compiler-" ++ show index, "--realise", compiler ++ "!out"]
  where
    isCompiler path =
      let name = takeFileName path
       in "-ghc-" `isInfixOf` name && ".drv" `isSuffixOf` name && not ("-deps.drv" `isSuffixOf` name)
    nixStore arguments = do
      let directory = takeDirectory (benchNix (optBench options))
          command = if directory == "." then "nix-store" else directory </> "nix-store"
      (code, output, errors) <- readCreateProcessWithExitCode (proc command arguments) ""
      when (code /= ExitSuccess) (die (unwords (command : arguments) ++ " failed:\n" ++ errors))
      pure output

-- | Build what is behind a link again, and fail if the result differs.
--
-- For a content-addressed derivation, `nix build --rebuild` ignores a different
-- result. A copy with one more variable has to be built, and gives the same path
-- only for the same content. For others with content-addressed inputs, it can only
-- check the resolved derivation, which the output names.
rebuildAndCompare :: Options -> FilePath -> FilePath -> FilePath -> FilePath -> IO CommandResult
rebuildAndCompare options logPath evaluated builtLink outLink = do
  built <- canonicalizePath builtLink
  start <- nowMillis
  outcome <- runExceptT $ do
    (path, derivation) <- nix ["derivation", "show", evaluated] "" >>= decode . fst >>= except . shownDerivation
    builds <-
      if isContentAddressed derivation
        then do
          now <- lift nowMillis
          copy <- trim . fst <$> nix ["derivation", "add"] (renderJson (JsonObject (withVariable ("again-" ++ show now) derivation)))
          (first, _) <- outputs evaluated
          (second, errors) <- outputs copy
          when (first /= second) . except . Left $
            unlines (("not deterministic: " ++ path ++ " gave different outputs") : lines first ++ ["and"] ++ lines second)
          pure errors
        else do
          information <- nix ["path-info", "--json", built] "" >>= decode . fst
          deriver <- except (pathInformation information >>= requiredString "deriver")
          snd <$> nix ["build", "--no-link", "-L", "--rebuild", deriver ++ "^*"] ""
    builds <$ nix ["build", built, "--out-link", outLink] ""
  end <- nowMillis
  either (appendUtf8File logPath) (const (pure ())) outcome
  pure
    CommandResult
      { commandExit = either (const 1) (const 0) outcome
      , commandWallMs = end - start
      , commandOutput = ""
      , commandErrors = either id id outcome
      , commandLog = logPath
      , commandText = "built again and compared"
      }
  where
    decode = except . parseJson
    outputs drv = nix ["build", "--no-link", "--print-out-paths", "-L", drv ++ "^*"] ""
    nix args input = do
      (code, out, err) <- lift (readCreateProcessWithExitCode (proc (benchNix (optBench options)) args) input)
      lift (appendUtf8File logPath (unlines [unwords (benchNix (optBench options) : args), err]))
      case code of
        ExitSuccess -> pure (out, err)
        ExitFailure _ -> except (Left err)
    shownDerivation value = do
      fields <- asObject "derivation show output" value
      -- Newer versions of Nix wrap the derivations.
      derivations <- maybe (Right fields) (asObject "derivations") (lookup "derivations" fields)
      case derivations of
        [(path, shown)] -> (,) path <$> asObject "derivation" shown
        _ -> Left "expected one derivation"
    isContentAddressed derivation =
      or
        [ -- A fixed output has a "hash" too.
          "hashAlgo" `elem` map fst output && "hash" `notElem` map fst output
        | Just (JsonObject outputs') <- [lookup "outputs" derivation]
        , (_, JsonObject output) <- outputs'
        ]
    withVariable value derivation =
      [ (name, if name == "env" then withEntry field' else field')
      | (name, field') <- derivation
      ]
      where
        withEntry (JsonObject variables) = JsonObject (("PENANCE_REBUILD", JsonString value) : variables)
        withEntry other = other

-- | The derivations a command built, including the checks of `--rebuild`.
builtDerivations :: String -> [String]
builtDerivations errors =
  [ takeWhile (/= '\'') (drop (length start) line)
  | line <- lines errors
  , start <- ["building '", "checking outputs of '"]
  , start `isPrefixOf` line
  ]

closureSize :: Options -> FilePath -> IO Integer
closureSize options path = do
  (code, output, errors) <- readCreateProcessWithExitCode (proc (benchNix (optBench options)) ["path-info", "--json", "-S", path]) ""
  when (code /= ExitSuccess) (die ("could not read the size of " ++ path ++ ":\n" ++ errors))
  orDie $ do
    fields <- parseJson output >>= pathInformation
    case lookup "closureSize" fields of
      Just (JsonNumber size) | [(bytes, "")] <- reads size -> Right bytes
      _ -> Left ("nix path-info gave no size for " ++ path)

-- | The first path in the output of `nix path-info --json`.
pathInformation :: Json -> Either String [(String, Json)]
pathInformation value =
  case value of
    JsonArray (JsonObject fields : _) -> Right fields
    -- Since Nix 2.19.
    JsonObject ((_, JsonObject fields) : _) -> Right fields
    _ -> Left "nix path-info gave no path"

report :: Options -> Report
report options =
  Report
    { reportSchema = ArchitecturePhaseBenchSchemaV1
    , reportTitle = "Architecture benchmark"
    , reportSettings =
        [ ("flake", Json.string (optFlake options))
        , ("matrix", Json.string (optMatrix options))
        , ("repeat", JsonNumber (show (optRepeat options)))
        , ("rebuild", Json.bool (optRebuild options))
        , ("dryRun", Json.bool (optDryRun options))
        ]
    , reportAllowed = allowedFailure options
    , reportSections = \rows ->
        [ ("Measurements", measurements rows)
        , ("Medians of evaluation and build (runs that built something)", medians rows)
        ]
    }

allowedFailure :: Options -> Row -> Bool
allowedFailure options row =
  (optAllowNotImplemented options && rowAction row == ArchitectureFailureAction)
    || (optAllowHaskellNixFailures options && optRebuild options && rowBackend row == HaskellNixBackend && rowAction row == BuildAction)

-- | The rows of a run, with Penance and haskell.nix side by side.
measurements :: [Row] -> [String]
measurements rows
  | null keys = []
  | otherwise =
      formatColumns widths ["RUN", "PHASE", "ACTION", "PENANCE", "HASKELL.NIX"]
        : [ formatColumns widths [run, phase, renderBenchmarkAction action, cell (pick PenanceBackend), cell (pick HaskellNixBackend)]
          | key@(run, phase, action) <- keys
          , let pick backend = find (\row -> keyOf row == key && rowBackend row == backend) measured
                best = minimum (map rowWallMs (filter succeededRow (filter ((== key) . keyOf) measured)))
                compared = all (maybe False (\row -> succeededRow row && not (wasCached row)) . pick) [PenanceBackend, HaskellNixBackend]
                cell = maybe "-" (\row -> renderSeconds (rowWallMs row) ++ suffix row ++ (if compared && rowWallMs row == best then " ✅" else ""))
          ]
  where
    measured = filter isMeasurement rows
    keys = nub (map keyOf measured)
    keyOf row = (rowRunId row, rowId row, rowAction row)
    widths = [4, maxTextWidth 24 (map rowId measured), 15, 20, 20]
    suffix row
      | not (succeededRow row) = " (" ++ renderBenchmarkStatus (rowStatus row) ++ ")"
      | wasCached row = " (cached)"
      | otherwise = ""

medians :: [Row] -> [String]
medians rows =
  [ formatColumns [maxTextWidth 24 (map rowId rows), 20, 20] (phase : map (renderSeconds . median) [ours, theirs])
  | phase <- nub (map rowId rows)
  , let totals = [(total PenanceBackend, total HaskellNixBackend) | run <- nub (map rowRunId rows), let total = runTotal run phase]
        complete = [(penance, haskellNix) | (Just penance, Just haskellNix) <- totals]
        (ours, theirs) = unzip complete
  , not (null complete)
  ]
  where
    runTotal run phase backend =
      case [row | row <- rows, isMeasurement row, rowRunId row == run, rowId row == phase, rowBackend row == backend] of
        -- A repeat answered from the store says nothing about build speed.
        both@[_, _] | all succeededRow both && not (any wasCached both) -> Just (sum (map rowWallMs both))
        _ -> Nothing

median :: [Integer] -> Integer
median values =
  case drop ((length values - 1) `div` 2) (sort values) of
    low : high : _ | even (length values) -> (low + high) `div` 2
    middle : _ -> middle
    [] -> 0

succeededRow :: Row -> Bool
succeededRow = benchmarkStatusSucceeded . rowStatus

-- | A successful build row whose outputs already existed, so nothing ran.
wasCached :: Row -> Bool
wasCached row = rowAction row == BuildAction && succeededRow row && null (rowBuilt row)

isMeasurement :: Row -> Bool
isMeasurement row = rowAction row `elem` [EvalDrvPathAction, BuildAction, BuildDryRunAction]
