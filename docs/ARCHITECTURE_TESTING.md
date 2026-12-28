# Architecture Testing

The architecture test suite turns the milestones in `docs/ARCHITECTURE.md` into
repeatable checks and benchmark rows. It has two jobs:

1. prove architecture invariants as implementation lands
2. compare real build time against haskell.nix at every project phase

The phase matrix lives in `tests/architecture/phase-matrix.json`. Rows have a
state:

- `comparison`: equivalent real penance build vs real haskell.nix build
- `failing`: a required comparison whose real penance build target does not
  exist yet, or whose architecture test is otherwise not implemented yet

Additional required functionality lives in
`tests/architecture/functionality-gap-matrix.json`. Rows remain `failing` until
a real benchmark, VM test, corpus sweep, or gate is implemented; converted rows
stay in the matrix as `comparison` rows backed by real targets.

## Run the Phase Benchmark

The total benchmark entrypoint is:

```sh
nix run .#bench
```

Keep this command total as new benchmark suites land. A new benchmark is not
fully wired until `nix run .#bench` runs it.

Standalone gap suites still fail by default. The total runner passes explicit
allow flags so `not_implemented` rows are retained in the metrics as recorded
gaps instead of making the aggregate benchmark fail. The rebuild pass also
allows haskell.nix-only `--rebuild` nondeterminism while continuing to fail any
penance measurement failure.

The matrix suites do not gate speed; the workflow benchmark in
`docs/BENCHMARKS.md` does. Rows answered from the store are marked `(cached)` and
get no winner.

```sh
nix run .#bench-architecture-phases
```

The underlying executable is `penance-architecture-bench`, built from the
`planner-bin` Haskell package.

```sh
nix run .#bench-architecture-phases
```

The runner performs real `nix build` commands by default. It also times
`drvPath` evaluation for the same attrs so eval cost and build realization cost
are visible side by side. At the end of each run it prints a human-readable
summary with the PASS/FAIL result, failure reasons, measured rows, and skipped
rows.

Results are written under:

```text
.penance/bench-results/architecture/<system>-<timestamp>/
  metrics.tsv
  metrics.jsonl
  summary.json
  logs/
  results/
```

Use `--dry-run` only for quick smoke checks. Architecture comparisons should use
the default real build mode. `--rebuild` builds only the top-level derivation of
each target again and checks that the result is the same; it is not a rebuild time.

Useful examples:

```sh
nix run .#bench-architecture-phases -- --list
nix run .#bench-architecture-phases -- --phase M2-static-unit-bench
nix run .#bench-architecture-phases -- --repeat 3 --keep-going
nix run .#bench-architecture-phases -- --rebuild --phase M4-module-granularity
```

## haskell.nix Baseline Coverage

```sh
nix run .#bench-haskell-nix-baseline -- --keep-going
```

This separate matrix lives in
`tests/architecture/haskell-nix-baseline-matrix.json`. It tracks the advertised
haskell.nix baseline that remains in scope for Penance: Cabal project
translation, component derivations, Hackage and Stackage package sets,
`shellFor` and GHC shell helpers, project cross compilation, project variants
and overrides, test/benchmark/check collection, and materialization/cache
workflows. Stack translation is documented out of scope in
`docs/ARCHITECTURE.md` because Cabal is the Backpack-aware solver of record.

Every baseline row is a `comparison` row, and the `haskell-nix-baseline-static`
check enforces that; a parity gap that reopens must be recorded in the
functionality-gap matrix instead.

Both sides of a comparison row do the same work through each tool's public
interface, at the same optimization level. The Hackage and Stackage rows build
the StateVar library without documentation; evaluation fails if the locked
version differs from the pinned `nightly-2026-03-27` snapshot. The shell row runs `cabal
build all` inside each development shell with no package repositories. The
cross row shares one cross GHC, so it measures the project machinery and not a
compiler bootstrap. The materialization row evaluates from a committed plan
(`penance.lock`, or `tests/bench/vs-haskell-nix/materialized`) to the program
derivation. Both sides use GHC 9.12.3.

## Architecture Functionality Gaps

```sh
nix run .#bench-architecture-functionality -- --keep-going
```

This matrix tracks required functionality outside the main phase matrix:
remaining M0 primitive probes, deeper M1 lock fixtures, M2 cutoff and dev-shell
projection gates, M3 cache behavior, M4 module-cutoff and
hs-boot/Template-Haskell checks, M5 Backpack rebuild behavior, M6 cross lanes,
M7 VM/deploy behavior, C9 operational lanes, timing thresholds, and corpus
coverage. `M4-module-cutoff-30` and
`M4-hs-boot-th-classification` compare programs built with `mode = "module"`
against haskell.nix. `M4-dynamic-derivation-emission`, `M4-hs-boot-th-proof`,
`M4-granularity-equivalence` and `M4-module-dependencies` are `proof` rows:
haskell.nix has no per-module derivations to compare with. So are
`M1-backpack-unit-id-substitution`, `M4-generated-modules`,
`M5-backpack-dev-projection` and `M5-backpack-rebuild-matrix`. Exact
rebuild cutoffs of module mode are enforced by the rebuild scenario rows.

The total benchmark runs this matrix too, so `nix run .#bench` remains the full
entrypoint. Direct runs still fail while any required rows remain
`not_implemented`; converted comparison rows are hard failures if their proof
target stops building.

## Rebuild Scenarios

```sh
nix run .#bench-rebuild-scenarios -- --keep-going
```

This suite reads `tests/architecture/rebuild-scenarios.json`. Most scenarios
copy the local flake to a temporary worktree, run a baseline
`nix build --dry-run`, apply the scenario edit, run the edited dry-run, and
diff the derivation sets. Dyndrv cutoff scenarios opt into `dyndrv-build-log`
mode: they warm a real baseline build, apply the edit, run a real edited build,
and assert the exact planner/module/assemble events observed in that edited
build log. Rows with a non-null `expectedMaxRebuildEvents` fail when the edited
count exceeds that bound; rows with `expectedRebuiltNames` also fail on any
missing or extra event. Rows without a bound are marked `failing` so current
rebuild counts are visible while the matching cutoff mechanism is still absent.
The total benchmark allows only those `not_implemented` rows; enforced bounds
remain hard failures.

Results are written under:

```text
.penance/bench-results/rebuild-scenarios/<system>-<timestamp>/
  metrics.tsv
  metrics.jsonl
  summary.json
  logs/
```

## Dynamic Derivation Probes

```sh
nix run .#bench-dynamic-probes
```

This suite covers the P2-P5 local and P7 dynamic-derivation primitives. One
text-hash, content-addressed planner registers a child derivation with
`nix derivation add`, writes the child drv text as its own output, and a
consumer follows the chain through `builtins.outputOf`; another planner runs
`nix store add-path` inside recursive Nix and emits a child derivation whose
`inputSrcs` includes the added path. The runner also builds a three-module
content-addressed `hi`/`o` cutoff toy locally and asserts the body-edit,
declaration-edit, and no-op build sets from real build logs. It compares two
salted planner derivations that must emit identical child drv JSON, and a
negative pair whose emitted child JSON intentionally differs. It builds the
planners' `^out^out` CLI chains, verifies second consumer builds perform no
builds, checks edited-payload liveness, records the added source input,
compares five forced rebuilds of the lock-built benchmark library `iface`
output, and confirms both intentionally corrupt child JSON and a corrupted
`.hi` hash fail their comparisons.

## Current Runnable Rows

| Phase | State | Penance target | haskell.nix target | Meaning today |
|---|---|---|---|---|
| M0 primitives | `comparison` | `penancePrimitiveProbes` | `haskellNixPrimitiveProbes` | committed Nix primitive probes and derivation show/add round-trips |
| M1 lock | `comparison` | `repentBenchPlan` | `haskellNixBenchPlan` | one checked benchmark lock solve versus one haskell.nix generated plan output; the multi-case lock proof remains `checks.repent-lock-proof` |
| M2 static simple | `comparison` | `penanceSimpleLibViaLock` | `haskellNixSimpleLib` | lock-built `simple-lib` component from `penanceProject`, with GHC-Wasm-canonicalized `iface`, real object/archive `out`, each with a package DB |
| M2 static bench | `comparison` | `penanceBenchViaLock` | `haskellNixBenchExe` | lock-built benchmark executable from `penanceProject`, compiling against `dbIface`, linking against `dbFull`, and smoke-testing generated output |
| M4 module bench | `comparison` | `penanceBenchDyndrv` | `haskellNixBenchExe` | `penanceProject` with `mode = "module"`: a recursive-Nix planner emitting per-module derivations plus final assembly; exact rebuild cutoff is enforced by M4 rebuild-scenarios rows |
| M5 Backpack | `comparison` | `penanceBackpackReal` | `haskellNixBackpackExe` | `list-user` from the Backpack fixture: indefinite library, implementation, instantiation, program |
| M6 cross | `comparison` | `penanceHaskellAarch64LinuxReal` | `haskellNixProjectCrossAarch64` | the same Haskell executable compiled for aarch64-linux with the same cross GHC: `penanceProject` with `compilerPackages` versus haskell.nix `projectCross` |
| M7 MSC | `comparison` | `penanceMscBundle` | `haskellNixMscBundle` | closureInfo-backed bundle artifacts and closure manifests |
| M7 warp | `comparison` | `penanceWarpLoop` | `haskellNixWarpBaseline` | device-cache closure manifest plus managed-service hot-swap symlink |

Those labels are deliberately explicit: a row is either a real measured target
or a failure. Future architecture work should add a failing row first, then turn
it into `comparison` only when there is a real target on both sides.

## Required Gates by Milestone

M0 primitives:

- Nix feature flag probes for CA derivations, dynamic derivations, and recursive Nix
- `builtins.outputOf` availability check
- JSON derivation show/add round-trip for penance and haskell.nix benchmark derivations
- dynamic-probes suite covers P2/P3 text-hash planner output consumed by
  `builtins.outputOf` and the `^out^out` CLI chain, plus P4 recursive-nix
  `add-path` feeding a child derivation source input and P5 local CA cutoff
  build-log assertions, and P7 salted planner determinism with a negative
  emitted-JSON comparison
- functionality-gap rows track the remaining P6 remote-builder probe:
  `M0-ca-cutoff-toy-remote`

M2 static unit cutoff:

- lock-backed local libraries have split content-addressed `iface` and `out`
  outputs; `iface` is produced by deserializing the real native GHC interface
  with GHC-Wasm, replacing its source hash with GHC's ABI hash, deriving a
  dependency-aware interface hash, and serializing it with its producer header
  intact; planner-owned staged object usage records are excluded for TH edges
- `penanceIfaceCanonicalizerProof` asserts deterministic output, body-edit
  convergence, API-edit divergence, primed and unsigned export preservation,
  dependency-key propagation and ordering, native consumer compilation, and
  wrong-version rejection for GHC 9.12.3 and 9.14.1 interfaces;
  GHC reads only its own series' interface format, so there is one committed
  Wasm canonicalizer per series
- `penanceParallelDeterminismProof` compiles modules with generated top-level
  names at `-O0` and `-O1`, one at a time and then three times on four cores with
  the flags the builders use, and requires identical interfaces and objects
- each library's `dbIface` and `dbFull` outputs drive executable compile and
  link steps separately
- dynamic-probes records a no-op build, an implementation-body edit that
  rebuilds only the library and link, and an export edit that also rebuilds
  the executable compile derivation

M1 lock:

- canonical `penance.lock` golden test for the benchmark fixture
- unit metadata for the StateVar fixture, including unit IDs, complete
  flags and edges, the Hackage sdist hash, and GHC boot-library markers
- deterministic repeated lock generation for the external fixture
- bounded parallel Hackage-expression generation, including proof that workers
  overlap and component units sharing one expression are generated only once
- reuse of unchanged on-disk Hackage expressions without invoking `cabal2nix`,
  plus explicit forced regeneration
- stale-lock rejection when the fixture dependency set changes
- explicit `project.pathBase = "project-root"` metadata for lock-local paths
- `repent --check` wired into `repentBench`
- haskell.nix `plan-nix` materialization wired into `haskellNixBenchPlan`
- Backpack unit IDs and substitutions, recomputed for two fixtures by `repentBench`
- per-target flag divergence fixture, which remains a functionality-gap row

M2 static unit builder:

- Wasm lowerer fixtures and a stale-lock negative control
- no-IFD eval proof for the lock-built benchmark executable, simple library,
  and StateVar external fixture
- unit builder for Hackage and local units
- the `c-sources` fixture projects a C source and header outside
  `hs-source-dirs`, requires a Cabal `cc-options` macro, archives the native
  object into a local library unit, and runs a linked executable
- the `dependency-inputs` check consumes an injected build header, records a
  native build tool, and proves runtime PATH/environment wrapping with
  caller-overridable defaults
- the `external-null-main-library` check rewrites a Hackage main-library unit
  to Cabal's null `component` representation, then proves its slice,
  package-database flag, and imported module remain usable
- `dbIface`/`dbFull` cutoff matrix covered by dynamic-probes for the lock-built
  benchmark library and executable consumer
- `.hi` determinism soak covered by dynamic-probes for the lock-built benchmark
  library `iface` output, including the `Bench.Model` deriving module
- dev shell compiles zero external packages
- phase benchmark rows updated so penance targets are real Haskell builds
- rebuild-scenarios no-op benchmark has an enforced zero-rebuild bound

M4 module dynamic derivations:

- `ghc -M` or GHC API DAG fixture
- per-module GHC compile fixture on the Template Haskell benchmark
- final executable link with output validation
- dynamic `nix derivation add` emission convergence on the real benchmark
- 30-module incremental cutoff test covered by `M4-module-cutoff-30` and the
  M4 rebuild-scenarios exact-set rows
- hs-boot ordering and Template Haskell classification covered by
  `M4-hs-boot-th-classification`; the TH dependency body-edit cutoff is covered
  by `M4-hs-boot-th-dep-body-edit`
- `penanceGeneratedModulesDyndrv` builds a program with `alex`, `happy` and
  `hsc2hs` modules, headers, and a splice that reads a file, and proves that a
  parser edit reaches only the parser and its importers. It also builds `c2hs`
  modules. `penanceGeneratedModules` builds the same programs in component mode
- `penanceCustomSetupDyndrv` and `penanceCustomSetup` build a `Configure` package
  and a `Custom` one that uses it, and compare the result with Cabal's
- `penanceBackpackModules` builds the programs of the Backpack fixtures
- `penanceGhc914Dyndrv` and `penanceGhc914` repeat these with GHC 9.14
- `penanceModuleDependencies` builds programs in a nested package that use a
  Hackage package, a local package, a sublibrary, and splices, and proves that a
  body edit in the local package reaches only the module that runs it

C9 operational switches:

- the granularity axis is covered by `penanceGranularityEquivalence`, which
  builds one program in component and module mode from the same committed lock
  and compares their output
- addressing, cache-anchor, Nix-version, and clean-store lanes remain
  functionality-gap rows

M5 Backpack:

- Cabal-derived indefinite and instantiation lock nodes
- implementation body/interface/signature rebuild matrix, covered by
  `penanceBackpackRebuildMatrix`
- `mixins` renaming, `requires`, `hiding`, and implementations from Hackage and
  GHC packages, covered by `penanceBackpackMixins`
- indefinite libraries that include each other, covered by
  `penanceBackpackLayers`
- HLS, `multi-repl` and Cabal on `repent projection`, covered by
  `penanceBackpackProjection`
- Cabal-valid Backpack real build fixture
- haskell.nix Backpack baseline target added to the phase matrix

M6 cross:

- aarch64-linux ELF target build through the raw fixed-ELF lane and the haskell.nix-overlay cross stdenv lane
- per-target toolchain tuple assertions
- cross target phase benchmark rows for penance and haskell.nix-overlay lanes
- native linux-builder VM smoke; full Haskell target build is covered by `HN-project-cross`

M7 fleet:

- MSC closureInfo-backed bundle with manifest
- warp closure manifest in a device-cache directory
- warp managed-service hot-swap symlink
- bundle size and closure path count comparisons
- NixOS VM install without experimental features and SSH deploy timing

## Benchmark Interpretation

Use three modes and keep them separate:

- ordinary build: includes substitution and realization time in the current
  store state
- `--rebuild`: forces local rebuilds and is the closest thing to compile-time
  measurement
- clean-store CI: measures cold path behavior and should be run on dedicated
  builders, not developer laptops

The suite writes both TSV and JSON so CI can graph wall time, closure NAR size,
and failure count over time. A milestone is not complete until its phase row is
`comparison`, required, and comparing equivalent real build products.
