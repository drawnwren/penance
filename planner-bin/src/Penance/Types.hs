module Penance.Types
  ( CompilerId (..)
  , IndexState (..)
  , ComponentKind (..)
  , renderComponentKind
  , PenanceSchema (..)
  , renderPenanceSchema
  , PhaseStatus (..)
  , parsePhaseStatus
  , renderPhaseStatus
  , BenchmarkBackend (..)
  , renderBenchmarkBackend
  , BenchmarkAction (..)
  , renderBenchmarkAction
  , BenchmarkStatus (..)
  , benchmarkStatusFromExit
  , benchmarkStatusSucceeded
  , renderBenchmarkStatus
  ) where

newtype CompilerId = CompilerId {renderCompilerId :: String}
  deriving (Eq, Ord, Show)

newtype IndexState = IndexState {renderIndexState :: String}
  deriving (Eq, Ord, Show)

data ComponentKind
  = LibraryKind
  | ForeignLibraryKind
  | ExecutableKind
  | TestSuiteKind
  | BenchmarkKind
  deriving (Eq, Ord, Show)

renderComponentKind :: ComponentKind -> String
renderComponentKind kind =
  case kind of
    LibraryKind -> "library"
    ForeignLibraryKind -> "foreign-library"
    ExecutableKind -> "executable"
    TestSuiteKind -> "test-suite"
    BenchmarkKind -> "benchmark"

data PenanceSchema
  = LockSchemaV3
  | ArchitecturePhaseMatrixSchemaV1
  | ArchitecturePhaseBenchSchemaV1
  | RebuildScenariosSchemaV1
  | RebuildBenchSchemaV1
  deriving (Eq, Ord, Show)

renderPenanceSchema :: PenanceSchema -> String
renderPenanceSchema schema =
  case schema of
    LockSchemaV3 -> "penance/lock/3"
    ArchitecturePhaseMatrixSchemaV1 -> "penance/architecture-phase-matrix/1"
    ArchitecturePhaseBenchSchemaV1 -> "penance/architecture-phase-bench/1"
    RebuildScenariosSchemaV1 -> "penance/rebuild-scenarios/1"
    RebuildBenchSchemaV1 -> "penance/rebuild-bench/1"

data PhaseStatus
  = ComparisonPhase
  | ProofPhase
  | FailingPhase
  deriving (Eq, Ord, Show)

parsePhaseStatus :: String -> Either String PhaseStatus
parsePhaseStatus value =
  case value of
    "comparison" -> Right ComparisonPhase
    "proof" -> Right ProofPhase
    "failing" -> Right FailingPhase
    _ -> Left ("unsupported phase status `" ++ value ++ "`")

renderPhaseStatus :: PhaseStatus -> String
renderPhaseStatus status =
  case status of
    ComparisonPhase -> "comparison"
    ProofPhase -> "proof"
    FailingPhase -> "failing"

data BenchmarkBackend
  = PenanceBackend
  | HaskellNixBackend
  | PhaseBackend
  deriving (Eq, Ord, Show)

renderBenchmarkBackend :: BenchmarkBackend -> String
renderBenchmarkBackend backend =
  case backend of
    PenanceBackend -> "penance"
    HaskellNixBackend -> "haskell.nix"
    PhaseBackend -> "phase"

data BenchmarkAction
  = ArchitectureFailureAction
  | SkippedAction
  | EvalDrvPathAction
  | BuildAction
  | BuildDryRunAction
  | -- | A build after an edit.
    RebuildAction
  deriving (Eq, Ord, Show)

renderBenchmarkAction :: BenchmarkAction -> String
renderBenchmarkAction action =
  case action of
    ArchitectureFailureAction -> "architecture_failure"
    SkippedAction -> "skipped"
    EvalDrvPathAction -> "eval_drv_path"
    BuildAction -> "build"
    BuildDryRunAction -> "build_dry_run"
    RebuildAction -> "rebuild"

data BenchmarkStatus
  = BenchmarkSucceeded
  | BenchmarkNotImplemented
  | BenchmarkUnsupported
  | BenchmarkFailed String
  deriving (Eq, Ord, Show)

benchmarkStatusFromExit :: Int -> BenchmarkStatus
benchmarkStatusFromExit code =
  if code == 0 then BenchmarkSucceeded else BenchmarkFailed (show code)

benchmarkStatusSucceeded :: BenchmarkStatus -> Bool
benchmarkStatusSucceeded BenchmarkSucceeded = True
benchmarkStatusSucceeded _ = False

renderBenchmarkStatus :: BenchmarkStatus -> String
renderBenchmarkStatus status =
  case status of
    BenchmarkSucceeded -> "0"
    BenchmarkNotImplemented -> "not_implemented"
    BenchmarkUnsupported -> "unsupported"
    BenchmarkFailed message -> message
