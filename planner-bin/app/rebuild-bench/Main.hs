-- | Checks which derivations Nix builds after an edit. Each scenario builds a
-- target in a copy of the flake, edits a file there, and builds it again.
module Main (main) where

import Control.Exception (onException)
import Control.Monad (foldM, forM_, unless, when)
import Data.List (find, intercalate, isInfixOf, isPrefixOf, sort, tails)
import Data.Maybe (fromMaybe, listToMaybe, mapMaybe)
import Penance.Bench.Common
import Penance.Json (Json (..))
import qualified Penance.Json as Json
import Penance.Json.Decode (Fields, asBool, asObject, asString, optional, requiredArray, requiredObject, requiredString)
import Penance.List (sortNub, trim)
import Penance.Types
  ( BenchmarkAction (..)
  , BenchmarkBackend (..)
  , BenchmarkStatus (..)
  , PenanceSchema (..)
  , renderBenchmarkStatus
  )
import Penance.Utf8.IO (readUtf8File, writeUtf8File)
import System.Directory
  ( canonicalizePath
  , copyFile
  , createDirectoryIfMissing
  , doesDirectoryExist
  , getCurrentDirectory
  , getTemporaryDirectory
  , listDirectory
  , removePathForcibly
  )
import System.Environment (getArgs, lookupEnv)
import System.Exit (die, exitSuccess)
import System.FilePath ((</>))
import System.IO (hPutStrLn, stderr)

data Options = Options
  { optBench :: BenchOptions
  , optFlake :: FilePath
  , optScenarios :: FilePath
  }
  deriving (Eq, Show)

data Scenario = Scenario
  { scenarioId :: String
  , scenarioMilestone :: String
  , scenarioTitle :: String
  , scenarioMode :: Mode
  , scenarioAttr :: String
  , scenarioEdit :: Maybe Edit
  , -- | The steps that must run after the edit, and no others.
    scenarioExpected :: [String]
  }
  deriving (Eq, Show)

-- | How the target is built, which decides what its steps are called.
data Mode
  = -- | The steps are the derivations that Nix builds.
    ComponentMode
  | -- | The steps are @planner@, @module:FILE@ and @assemble@.
    ModuleMode
  deriving (Eq, Show)

data Edit = Edit
  { editFile :: FilePath
  , editFind :: String
  , editReplace :: String
  , -- | Whether it changes what other modules see.
    editInterface :: Bool
  }
  deriving (Eq, Show)

main :: IO ()
main = do
  options <- parseOptions =<< getArgs
  scenarios <- readMatrix RebuildScenariosSchemaV1 "scenarios" decodeScenario (optScenarios options)
  if benchList (optBench options)
    then forM_ scenarios $ \scenario ->
      putStrLn (formatColumns [maxTextWidth 0 (map scenarioId scenarios), 30] [scenarioId scenario, scenarioAttr scenario] ++ " " ++ scenarioTitle scenario)
    else do
      chosen <- selectRows scenarioId (benchOnly (optBench options)) scenarios
      runReport (optBench options) (report options) $ \system directory ->
        foldM (next options system directory) [] chosen
  where
    next options system directory rows scenario
      | any rowFailed rows && not (benchKeepGoing (optBench options)) = pure rows
      | otherwise = do
          hPutStrLn stderr ("rebuild scenario " ++ scenarioId scenario ++ " (" ++ scenarioTitle scenario ++ ")")
          (rows ++) . (: []) <$> runScenario options system directory scenario

parseOptions :: [String] -> IO Options
parseOptions args = do
  here <- getCurrentDirectory
  outDir <- lookupEnv "PENANCE_REBUILD_BENCH_OUT"
  scenarios <- lookupEnv "PENANCE_REBUILD_SCENARIOS"
  bench <- defaultBenchOptions (fromMaybe (here </> ".penance" </> "bench-results" </> "rebuild-scenarios") outDir)
  go
    Options
      { optBench = bench
      , optFlake = here
      , optScenarios = fromMaybe (here </> "tests" </> "architecture" </> "rebuild-scenarios.json") scenarios
      }
    args
  where
    go options arguments
      | Just (bench, rest) <- benchOption "--scenario" (optBench options) arguments = go options {optBench = bench} rest
      | otherwise =
          case arguments of
            [] -> pure options
            "--flake" : value : rest -> go options {optFlake = value} rest
            "--scenarios" : value : rest -> go options {optScenarios = value} rest
            flag : _
              | flag `elem` ["-h", "--help"] -> putStr usage >> exitSuccess
              | otherwise -> die ("unknown option: " ++ flag)

usage :: String
usage =
  unlines $
    [ "usage: penance-rebuild-bench [options]"
    , ""
    , "Builds targets in copies of a flake, edits a file there, builds again, and"
    , "compares what Nix built with what the scenario expects."
    , ""
    , "Options:"
    , "  --flake PATH         local flake to copy (default: current directory)"
    , "  --scenarios PATH     rebuild scenario JSON"
    ]
      ++ benchOptionsUsage "--scenario"

decodeScenario :: Json -> Either String Scenario
decodeScenario value = do
  fields <- asObject "scenario" value
  mode <- requiredString "mode" fields
  fixture <- requiredString "fixture" fields
  Scenario
    <$> requiredString "id" fields
    <*> requiredString "milestone" fields
    <*> requiredString "title" fields
    <*> case mode of
      "component" -> Right ComponentMode
      "module" -> Right ModuleMode
      _ -> Left ("unknown mode `" ++ mode ++ "`")
    <*> requiredString "attr" fields
    <*> optional "edit" (\edit -> asObject "edit" edit >>= decodeEdit fixture) fields
    <*> (sort <$> requiredArray "expected" (asString "expected") fields)

decodeEdit :: FilePath -> Fields -> Either String Edit
decodeEdit fixture fields = do
  patch <- requiredObject "patch" fields
  Edit
    <$> ((fixture </>) <$> requiredString "file" fields)
    <*> requiredString "find" patch
    <*> requiredString "replace" patch
    <*> (fromMaybe False <$> optional "changesInterface" (asBool "changesInterface") fields)

runScenario :: Options -> String -> FilePath -> Scenario -> IO Row
runScenario options system directory scenario = do
  temporary <- getTemporaryDirectory
  stamp <- timestamp
  let root = temporary </> "penance-rebuild-" ++ name ++ "-" ++ stamp
      repo = root </> "repo"
      keep = hPutStrLn stderr ("kept " ++ root)
  row <- (copyFlake (optFlake options) repo >> buildTwice repo) `onException` keep
  if rowFailed row then keep else removePathForcibly root
  pure row
  where
    name = sanitize (scenarioId scenario)
    buildTwice repo = do
      let nix step = runCommand (Just repo) (directory </> "logs" </> name ++ "-" ++ step ++ ".log") (benchNix (optBench options))
          -- Without `path:`, Nix would take a Git repository above the copy.
          target = "path:" ++ repo ++ "#packages." ++ system ++ "." ++ scenarioAttr scenario
          build step =
            case scenarioMode scenario of
              ComponentMode -> (: []) <$> nix step ["build", target, "--no-link", "-L"]
              ModuleMode -> do
                planner <- nix (step ++ "-planner") ["build", target ++ "Planner", "--no-link", "--print-out-paths", "-L"]
                case filter (not . null) (map trim (lines (commandOutput planner))) of
                  emitted : _ | succeeded planner -> (\program -> [planner, program]) <$> nix step ["build", emitted ++ "^out", "--no-link", "-L"]
                  _ -> pure [planner {commandExit = max 1 (commandExit planner)}]
      -- A first build that is answered from the store would leave the second
      -- with more to do, so both builds see sources that were never built.
      when (scenarioMode scenario == ModuleMode) $
        forM_ (scenarioEdit scenario) $ \edit ->
          changeFile (repo </> editFile edit) (fmap Right . addComment)
      baseline <- build "baseline"
      forM_ (scenarioEdit scenario) $ \edit ->
        changeFile (repo </> editFile edit) $ \contents ->
          case replaceOnce (editFind edit) (editReplace edit) contents of
            Nothing -> pure (Left ("does not contain " ++ show (editFind edit)))
            Just edited
              | scenarioMode scenario == ComponentMode -> pure (Right edited)
              | editInterface edit -> Right <$> addExport edited
              | otherwise -> Right <$> addComment edited
      evaluation <- nix "edited-eval" ["eval", "--raw", target ++ ".drvPath"]
      edited <- build "edited"
      let commands = baseline ++ evaluation : edited
          built = steps (scenarioMode scenario) (concatMap (lines . commandErrors) edited)
      pure
        Row
          { rowRunId = "r1"
          , rowId = scenarioId scenario
          , rowMilestone = scenarioMilestone scenario
          , rowTitle = scenarioTitle scenario
          , rowBackend = PenanceBackend
          , rowAttr = Just (scenarioAttr scenario)
          , rowAction = RebuildAction
          , rowStatus =
              case find (not . succeeded) commands of
                Just failed -> BenchmarkFailed ("exit " ++ show (commandExit failed))
                Nothing
                  | built == scenarioExpected scenario -> BenchmarkSucceeded
                  | otherwise -> BenchmarkFailed "unexpected builds"
          , -- Only what a developer waits for after the edit.
            rowWallMs = sum (map commandWallMs (evaluation : edited))
          , rowDrvPath = if succeeded evaluation then Just (trim (commandOutput evaluation)) else Nothing
          , rowOutPath = Nothing
          , rowClosureNarSize = 0
          , rowBuilt = built
          , rowLogs = map commandLog commands
          , rowDetail =
              case find (not . succeeded) commands of
                Just failed -> commandText failed ++ "; see " ++ commandLog failed
                Nothing -> "built " ++ list built ++ "; expected " ++ list (scenarioExpected scenario)
          }
    list [] = "nothing"
    list values = intercalate ", " values

-- | What ran, according to the output of `nix build -L`.
steps :: Mode -> [String] -> [String]
steps mode = sortNub . mapMaybe step
  where
    step line =
      case mode of
        ComponentMode -> drop 33 . takeWhile (/= '\'') <$> after "building '/nix/store/" line
        ModuleMode
          | Just derivation <- after "building '" line, "dyndrv-planner.drv.drv" `isInfixOf` derivation -> Just "planner"
          | Just source <- after "compiled penance-dyndrv-module " line -> Just ("module:" ++ trim source)
          | "assembled penance-bench-dyndrv" `isInfixOf` line -> Just "assemble"
          | otherwise -> Nothing

-- | The rest of a text after the first of these.
after :: String -> String -> Maybe String
after needle text = listToMaybe [drop (length needle) rest | rest <- tails text, needle `isPrefixOf` rest]

replaceOnce :: String -> String -> String -> Maybe String
replaceOnce needle new text =
  case after needle text of
    Nothing -> Nothing
    Just rest -> Just (take (length text - length rest - length needle) text ++ new ++ rest)

changeFile :: FilePath -> (String -> IO (Either String String)) -> IO ()
changeFile path change = do
  contents <- readUtf8File path
  changed <- change contents
  either (die . ((path ++ " ") ++)) (writeUtf8File path) changed

-- | A change that no interface shows.
addComment :: String -> IO String
addComment contents = do
  now <- nowMillis
  pure (contents ++ "\n  -- rebuild scenario " ++ show now ++ "\n")

addExport :: String -> IO String
addExport contents = do
  now <- nowMillis
  let binding = "penanceRebuildScenario" ++ show now
  pure (contents ++ "\n" ++ binding ++ " :: String\n" ++ binding ++ " = \"" ++ show now ++ "\"\n")

copyFlake :: FilePath -> FilePath -> IO ()
copyFlake flake destination = do
  source <- canonicalizePath flake
  exists <- doesDirectoryExist source
  unless exists (die ("--flake must be a local directory: " ++ flake))
  copyDirectory source destination
  where
    copyDirectory from to = do
      createDirectoryIfMissing True to
      entries <- listDirectory from
      forM_ (filter (not . skipped) entries) $ \entry -> do
        isDirectory <- doesDirectoryExist (from </> entry)
        (if isDirectory then copyDirectory else copyFile) (from </> entry) (to </> entry)
    -- Nix would copy them to the store for each command.
    skipped entry = entry `elem` [".git", ".penance", ".direnv", "bench-results", "dist-newstyle", "result"] || "result-" `isPrefixOf` entry

report :: Options -> Report
report options =
  Report
    { reportSchema = RebuildBenchSchemaV1
    , reportTitle = "Rebuild scenario"
    , reportSettings = [("flake", Json.string (optFlake options)), ("scenarios", Json.string (optScenarios options))]
    , reportAllowed = const False
    , reportSections = \rows ->
        [ ( "Measurements"
          , map
              (formatColumns [maxTextWidth 24 (map rowId rows), 20, 6, 9])
              (["SCENARIO", "STATUS", "BUILT", "WALL"] : [[rowId row, renderBenchmarkStatus (rowStatus row), show (length (rowBuilt row)), renderSeconds (rowWallMs row)] | row <- rows])
          )
        ]
    }
