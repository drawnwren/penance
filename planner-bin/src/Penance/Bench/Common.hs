-- | What the benchmark programs share: their rows, the files they write, and how
-- they run Nix.
module Penance.Bench.Common
  ( -- * Input
    readMatrix
  , orDie
  , BenchOptions (..)
  , defaultBenchOptions
  , benchOption
  , benchOptionsUsage
  , selectRows
    -- * Running commands
  , CommandResult (..)
  , succeeded
  , runCommand
  , nowMillis
  , timestamp
    -- * Results
  , Row (..)
  , table
  , Report (..)
  , runReport
  , rowFailed
    -- * Text
  , Metric (..)
  , readMetric
  , formatColumns
  , maxTextWidth
  , renderSeconds
  , sanitize
  )
where

import Control.Monad (unless, when)
import Data.Char (isAlphaNum, isDigit)
import Data.List (intercalate)
import Data.Maybe (fromMaybe, listToMaybe)
import Data.Time.Clock (getCurrentTime)
import Data.Time.Clock.POSIX (getPOSIXTime)
import Data.Time.Format (defaultTimeLocale, formatTime)
import Penance.Json (Json (..), parseJson, renderJson)
import qualified Penance.Json as Json
import Penance.Json.Decode (asObject, requiredArray, requiredString)
import Penance.List (trim)
import Penance.Types
  ( BenchmarkAction (..)
  , BenchmarkBackend
  , BenchmarkStatus (..)
  , PenanceSchema
  , benchmarkStatusSucceeded
  , renderBenchmarkAction
  , renderBenchmarkBackend
  , renderBenchmarkStatus
  , renderPenanceSchema
  )
import Penance.Utf8.IO (readUtf8File, writeUtf8File)
import System.Directory (createDirectoryIfMissing)
import System.Environment (lookupEnv)
import System.Exit (ExitCode (..), die, exitFailure)
import System.FilePath ((</>))
import System.IO (hPutStr, stderr)
import System.Process (CreateProcess (cwd), proc, readCreateProcessWithExitCode)

-- | The rows of a JSON file with this schema, under this name.
readMatrix :: PenanceSchema -> String -> (Json -> Either String a) -> FilePath -> IO [a]
readMatrix schema name decode path = do
  contents <- readUtf8File path
  either (die . ((path ++ ": ") ++)) pure $ do
    fields <- parseJson contents >>= asObject "the file"
    found <- requiredString "schema" fields
    unless (found == renderPenanceSchema schema) (Left ("unexpected schema `" ++ found ++ "`"))
    requiredArray name decode fields

-- | The value, or the end of the program with the message.
orDie :: Either String a -> IO a
orDie = either die pure

-- | The options that both matrix benchmarks have.
data BenchOptions = BenchOptions
  { benchNix :: FilePath
  , benchSystem :: Maybe String
  , benchOutDir :: FilePath
  , -- | Run only these rows, or all.
    benchOnly :: [String]
  , benchKeepGoing :: Bool
  , benchList :: Bool
  }
  deriving (Eq, Show)

defaultBenchOptions :: FilePath -> IO BenchOptions
defaultBenchOptions outDir = do
  nix <- fromMaybe "nix" <$> lookupEnv "PENANCE_NIX_BIN"
  pure BenchOptions {benchNix = nix, benchSystem = Nothing, benchOutDir = outDir, benchOnly = [], benchKeepGoing = False, benchList = False}

-- | Applies the first of these arguments if it is such an option, and returns the
-- arguments after it. The first parameter is the option that selects a row.
benchOption :: String -> BenchOptions -> [String] -> Maybe (BenchOptions, [String])
benchOption only options arguments =
  case arguments of
    "--system" : value : rest -> Just (options {benchSystem = Just value}, rest)
    "--out-dir" : value : rest -> Just (options {benchOutDir = value}, rest)
    "--keep-going" : rest -> Just (options {benchKeepGoing = True}, rest)
    "--list" : rest -> Just (options {benchList = True}, rest)
    name : value : rest | name == only -> Just (options {benchOnly = benchOnly options ++ [value]}, rest)
    _ -> Nothing

benchOptionsUsage :: String -> [String]
benchOptionsUsage only =
  [ "  --system SYSTEM      Nix system (default: builtins.currentSystem)"
  , "  --out-dir DIR        output directory"
  , "  " ++ take 21 (only ++ " ID" ++ repeat ' ') ++ "run only this row; may be repeated"
  , "  --keep-going         continue after a failed row"
  , "  --list               print the rows and exit"
  , "  -h, --help           show this help"
  ]

-- | The selected rows. A name that selects nothing is a mistake.
selectRows :: (a -> String) -> [String] -> [a] -> IO [a]
selectRows name only rows = do
  case filter (`notElem` map name rows) only of
    unknown : _ -> die ("there is no row `" ++ unknown ++ "`")
    [] -> pure ()
  pure (filter (\row -> null only || name row `elem` only) rows)

data CommandResult = CommandResult
  { commandExit :: Int
  , commandWallMs :: Integer
  , commandOutput :: String
  , commandErrors :: String
  , commandLog :: FilePath
  , commandText :: String
  }
  deriving (Eq, Show)

succeeded :: CommandResult -> Bool
succeeded = (== 0) . commandExit

-- | Runs a command in a directory and writes what it printed to a log.
runCommand :: Maybe FilePath -> FilePath -> FilePath -> [String] -> IO CommandResult
runCommand directory logPath command arguments = do
  start <- nowMillis
  (code, output, errors) <- readCreateProcessWithExitCode (proc command arguments) {cwd = directory} ""
  end <- nowMillis
  let text = unwords (command : arguments)
      status = case code of
        ExitSuccess -> 0
        ExitFailure number -> number
  writeUtf8File logPath . unlines $
    ["command: " ++ text]
      ++ maybe [] (\path -> ["directory: " ++ path]) directory
      ++ ["status: " ++ show status, "wall_ms: " ++ show (end - start), "", "stdout:", output, "", "stderr:", errors]
  pure
    CommandResult
      { commandExit = status
      , commandWallMs = end - start
      , commandOutput = output
      , commandErrors = errors
      , commandLog = logPath
      , commandText = text
      }

nowMillis :: IO Integer
nowMillis = round . (* 1000) <$> getPOSIXTime

timestamp :: IO String
timestamp = formatTime defaultTimeLocale "%Y%m%dT%H%M%SZ" <$> getCurrentTime

-- | One measurement.
data Row = Row
  { rowRunId :: String
  , rowId :: String
  , rowMilestone :: String
  , rowTitle :: String
  , rowBackend :: BenchmarkBackend
  , rowAttr :: Maybe String
  , rowAction :: BenchmarkAction
  , rowStatus :: BenchmarkStatus
  , rowWallMs :: Integer
  , rowDrvPath :: Maybe FilePath
  , rowOutPath :: Maybe FilePath
  , rowClosureNarSize :: Integer
  , -- | The derivations that Nix built, or the steps they stand for.
    rowBuilt :: [String]
  , rowLogs :: [FilePath]
  , -- | What ran, or why nothing did.
    rowDetail :: String
  }
  deriving (Eq, Show)

-- | The columns of the TSV file, which are also the fields in the JSON file.
columns :: [(String, Row -> Json)]
columns =
  [ ("run_id", Json.string . rowRunId)
  , ("phase_id", Json.string . rowId)
  , ("milestone", Json.string . rowMilestone)
  , ("title", Json.string . rowTitle)
  , ("backend", Json.string . renderBenchmarkBackend . rowBackend)
  , ("attr", optional . rowAttr)
  , ("action", Json.string . renderBenchmarkAction . rowAction)
  , ("status", Json.string . renderBenchmarkStatus . rowStatus)
  , ("wall_ms", number . rowWallMs)
  , ("drv_path", optional . rowDrvPath)
  , ("out_path", optional . rowOutPath)
  , ("closure_nar_size", number . rowClosureNarSize)
  , ("built", number . toInteger . length . rowBuilt)
  , ("built_names", Json.stringArray . rowBuilt)
  , ("logs", Json.stringArray . rowLogs)
  , ("detail", Json.string . rowDetail)
  ]
  where
    optional = maybe JsonNull Json.string

number :: Integer -> Json
number = JsonNumber . show

-- | The rows as a table, with a header.
table :: [Row] -> [[String]]
table rows = map fst columns : [[cell (value row) | (_, value) <- columns] | row <- rows]
  where
    cell value =
      case value of
        JsonString text -> map (\char -> if char `elem` "\t\n" then ' ' else char) text
        JsonNumber text -> text
        JsonArray values -> intercalate "," (map cell values)
        _ -> ""

-- | A run of a benchmark, as it is written to files and shown.
data Report = Report
  { reportSchema :: PenanceSchema
  , reportTitle :: String
  , -- | What ran, for the JSON file.
    reportSettings :: [(String, Json)]
  , -- | The failures that do not fail the run.
    reportAllowed :: Row -> Bool
  , -- | Sections after the failures, each a title and its lines.
    reportSections :: [Row] -> [(String, [String])]
  }

rowFailed :: Row -> Bool
rowFailed row = rowAction row /= SkippedAction && not (benchmarkStatusSucceeded (rowStatus row))

-- | Calls the action with the system and a new directory for the run, which has a
-- @logs@ directory. Writes and shows its rows, and exits with 1 if one failed.
runReport :: BenchOptions -> Report -> (String -> FilePath -> IO [Row]) -> IO ()
runReport options report run = do
  system <- maybe currentSystem pure (benchSystem options)
  stamp <- timestamp
  let directory = benchOutDir options </> system ++ "-" ++ stamp
  createDirectoryIfMissing True (directory </> "logs")
  rows <- run system directory
  let recorded = filter rowFailed rows
      allowed = filter (reportAllowed report) recorded
      failures = filter (not . reportAllowed report) recorded
      summary =
        unlines $
          [ reportTitle report ++ " summary"
          , "  system: " ++ system
          , "  result: " ++ (if null failures then "PASS" else "FAIL (" ++ show (length failures) ++ " failure(s))")
          , "  rows: " ++ show (length rows)
          , "  output: " ++ directory
          ]
            ++ concat
              [ ["", title ++ ":"] ++ (if null content then ["  none"] else map ("  " ++) content)
              | (title, content) <- ("Failures", map failureLine failures) : ("Allowed failures", map failureLine allowed) : reportSections report rows
              ]
  writeUtf8File (directory </> "metrics.tsv") (unlines (map (intercalate "\t") (table rows)))
  writeUtf8File (directory </> "summary.txt") summary
  writeUtf8File (directory </> "summary.json") . (++ "\n") . renderJson . Json.object $
    [ ("schema", Json.string (renderPenanceSchema (reportSchema report)))
    , ("created", Json.string stamp)
    , ("system", Json.string system)
    ]
      ++ reportSettings report
      ++ [ ("failures", number (toInteger (length failures)))
         , ("allowedFailures", number (toInteger (length allowed)))
         , ("rows", Json.array [Json.object [(name, value row) | (name, value) <- columns] | row <- rows])
         ]
  hPutStr stderr summary
  unless (null failures) exitFailure
  where
    failureLine row = rowId row ++ " [" ++ renderBenchmarkStatus (rowStatus row) ++ "]: " ++ rowDetail row
    currentSystem = do
      (code, output, errors) <-
        readCreateProcessWithExitCode (proc (benchNix options) ["eval", "--raw", "--impure", "--expr", "builtins.currentSystem"]) ""
      when (code /= ExitSuccess) (die ("could not detect the Nix system:\n" ++ errors))
      pure (trim output)

-- | A row of a suite's own table, as the summary of all suites shows it.
data Metric = Metric
  { metricScenario :: String
  , metricStatus :: String
  , metricWall :: String
  , metricCount :: String
  }
  deriving (Eq, Show)

-- | Finds the columns by name in the table's header. A table without one of them
-- gets a dash, never the value of another column.
readMetric :: [String] -> [String] -> Metric
readMetric header row =
  Metric
    { metricScenario = unwords (filter (/= missing) [column ["scenario_id", "scenario", "phase_id"], column ["backend"]])
    , metricStatus = column ["status"]
    , metricWall = case column ["wall_ms", "total_ms"] of
        ms | all isDigit ms -> renderSeconds (read ms)
        _ -> case column ["wall_seconds"] of
          seconds | seconds /= missing -> seconds ++ "s"
          _ -> missing
    , metricCount = column ["built"]
    }
  where
    missing = "-"
    column names =
      fromMaybe missing (listToMaybe [value | name <- names, (title, value) <- zip header row, title == name, not (null value)])

formatColumns :: [Int] -> [String] -> String
formatColumns widths values = unwords (zipWith padRight widths values)
  where
    padRight width text = take width (text ++ repeat ' ')

maxTextWidth :: Int -> [String] -> Int
maxTextWidth minimumWidth values = max minimumWidth (maximum (0 : map length values))

renderSeconds :: Integer -> String
renderSeconds ms
  | ms == 0 = "-"
  | otherwise = show (centiseconds `div` 100) ++ "." ++ drop 1 (show (100 + centiseconds `mod` 100)) ++ "s"
  where
    centiseconds = (ms + 5) `div` 10

sanitize :: String -> String
sanitize = map (\ch -> if isAlphaNum ch || ch `elem` ("._-" :: String) then ch else '-')
