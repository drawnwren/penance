# Benchmarks and tests

`nix flake check` runs the correctness checks. The benchmarks are separate, take much
longer, and need Determinate Nix as the `nix` on your `PATH` (or in
`PENANCE_NIX_BIN`).

## Workflow benchmark

This suite says what using Penance feels like, and is the only one with a speed gate:

```sh
nix run .#bench-workflows
nix run .#bench-workflows -- --list
nix run .#bench-workflows -- --scenarios body-leaf,no-op --repeat 1
```

It times developer actions on `tests/bench/workflows/project`: four packages, 120
library modules, and aeson, lens and servant among the dependencies. The project is
written by `tests/bench/workflows/Generate.hs`; change the generator, not its output.
Three backends can run:

- `penance`: `penanceProject` through a consumer flake, with public defaults
- `haskell-nix`: the same project through `cabalProject'`
- `cabal`: `cabal build -O0` in an open development shell

All use GHC 9.12.3 and compile local code with `-O0`, without profiling or
documentation. Every repeat makes a new edit, so none can be answered from the store,
and a repeat that should build but builds nothing fails the run. Evaluation and build
time are recorded separately. Dependencies and tools are built before timing. Without
the IOG cache, haskell.nix first builds GHC from source.

`--require-penance-faster` compares medians for `cold-local`, `no-op`, the four edits
and `type-error`. `nix run .#bench` passes it.

In the [latest recorded run](benchmarks/2026-12-28-splices-x86_64-linux-ghc-9.12.3.md),
Penance was faster than haskell.nix in every scenario, and slower than cabal in every
one but `cold-local`.

Nix asks each binary cache about every derivation before building it, one cache after
another for content-addressed ones. With five caches that was about 2 s per
derivation, so compare runs only between machines with the same `substituters`.

Record results that are meant to be quoted under `docs/benchmarks/`, with the machine
they came from, and remove the run they replace. `.github/workflows/bench.yml` runs
the suite by hand on a self-hosted runner labelled `penance-bench`.

## megacorp

[megacorp](https://github.com/TravisWhitaker/megacorp) is Travis Whitaker's example of a
company's haskell.nix setup. It was not written with Penance in mind: a Stackage
snapshot, a relocatable GHC, `standalone` foreign libraries, FFTW and Vulkan.

```sh
nix run .#bench-megacorp
nix run .#bench-megacorp -- --scenarios body-leaf --repeat 1
nix run .#bench-megacorp -- --equal-work
```

`tests/bench/megacorp` changes only megacorp's GHC, to 9.12.3. For Penance it adds a
`cabal.project`, a lock, and the fixes that the newer GHC and Nixpkgs need: relaxed bounds,
an override of `sdl2`, and a patch of two lines to a Vulkan example. The first run builds
haskell.nix's GHC and the Vulkan bindings, which takes long.

In the [latest recorded run](benchmarks/2026-12-29-megacorp-x86_64-linux-ghc-9.12.3.md),
Penance took between a third and a bit over half of haskell.nix's time, and about half
where both do the same work.

## All suites

`nix run .#bench` runs everything below and ends with one summary. Results go to
`.penance/bench-results/`. A new suite is not finished until this command runs it: add its
program to `suites` in `nix/harness/apps.nix`, and a row to `planner-bin/app/bench/Main.hs`.

| App | What it shows |
|---|---|
| `bench-workflows` | Speed of developer actions; see above |
| `bench-megacorp` | Speed on someone else's haskell.nix project; see above |
| `bench-architecture-phases` | Equal targets build with Penance and haskell.nix, for each haskell.nix feature in scope |
| `bench-architecture-functionality` | Required features, including those that are missing |
| `bench-rebuild-scenarios` | Exactly which derivations an edit rebuilds |
| `bench-dynamic-probes` | The Nix primitives that module mode and cutoff rely on |
| `bench-surface-parity` | Same package and component names as Cabal and haskell.nix |
| `validate-hackage-package` | Surface parity for any Hackage package |
| `bench-stackage-package` | Dependency closure of a package in a Stackage snapshot |

All suites but the first two are there for correctness. Their times are recorded, but a
target that is already in the store is marked `(cached)`, and none has a speed gate.

`nix run .#bench` takes `--stackage-dry-run`, and reads
`PENANCE_BENCH_HACKAGE_PACKAGE` (default `StateVar-1.2.2`) and
`PENANCE_BENCH_STACKAGE_PACKAGE` (default `StateVar`).

Each suite writes tab-separated tables below its own directory, and the summary shows the
columns `scenario`, `status`, `wall_ms` and `built` of every `*.tsv` file there.

### Matrix suites

`bench-architecture-phases` and `bench-architecture-functionality` read
`phase-matrix.json` and `functionality-gap-matrix.json` in `tests/architecture/`. Each
row has a status:

- `comparison`: both sides build the same thing, at the same optimization level
- `proof`: a Penance feature that haskell.nix has no equivalent for
- `failing`: required, but no real target exists yet

`failing` rows fail the suite when it runs on its own. `nix run .#bench` records them
as gaps instead. Add one before starting new work, and change it only when a real
target exists. The check `benchmark-matrices` fails if a row names a target that the
flake does not have.

```sh
nix run .#bench-architecture-phases -- --list
nix run .#bench-architecture-phases -- --phase M5-backpack
nix run .#bench-architecture-functionality -- --keep-going
```

`--rebuild` builds the top-level derivation of each target a second time and compares
the results. It checks reproducibility and is not a rebuild time.

### Rebuild scenarios

Each scenario in `tests/architecture/rebuild-scenarios.json` builds a target in a copy of
the flake, makes its `edit`, builds again, and compares what Nix built with `expected`.
With `"mode": "component"`, `expected` has the names of derivations. With
`"mode": "module"` it has `planner`, `module:FILE` and `assemble`. An edit with
`"changesInterface": true` also adds an export.

### Hackage and Stackage

```sh
nix run .#validate-hackage-package -- colour-2.3.6
nix run .#bench-stackage-package -- nightly-2026-03-27 StateVar
nix run .#bench-stackage-package -- --dry-run nightly-2026-03-27 servant
```

The first compares names only, and does not show that the package compiles. The second
times Penance's plan, and haskell.nix's build of the package with its dependencies. Both
make a project that `nix/harness/package-comparison.nix` builds.

## What the checks cover

| Check | Proves |
|---|---|
| `penance-tests` | Unit tests of the Haskell code |
| `repent-lock-proof`, `hackage-lock-resolution`, `allow-newer` | Locks are reproducible, stale ones are rejected, and relaxed bounds reach only the named package |
| `stale-lock` | Shells and `repent` work with a lock that does not fit the project, and builds refuse it |
| `lowerer-wasm-provenance` | The committed planner gives the expected result and rejects a stale lock |
| `planner-wasm-provenance` | The committed Wasm file matches its source |
| `iface-canonicalizer-proof` | Body edits keep an interface, API edits change it |
| `parallel-determinism-proof` | Parallel compiles give identical output |
| `splice-depends`, `local-th-dependency` | Splices see the libraries they run, and only those cause rebuilds |
| `incremental` | `incrementalFrom` recompiles only what changed, with the same result |
| `hie` | HLS checks projects with the `hie.yaml` that `repent` writes, without Cabal |
| `backpack-*` | See [Backpack](BACKPACK.md) |
| `benchmark-matrices`, `workflow-bench-static` | Benchmark targets exist, no proof is left out, scripts have no lint, and the generated project is current |
| `generated-modules`, `custom-setup`, `c-sources`, `native-name-collision` | Preprocessors, setup scripts, C code and native libraries |
| `same-as-cabal` | The programs of nearly all fixtures print the same when Cabal builds them |
| `unsupported-field` | Penance refuses a `.cabal` field that it cannot follow, in that component only |
| `shared-package-set`, `dependency-inputs`, `first-lock-shell` | The matching parts of `penanceProject` |
| `*-9_14` | The same with GHC 9.14 |

Module mode needs `dynamic-derivations` and `recursive-nix`, which `nix flake check` must
work without. Its proofs are packages, such as `penanceModuleDependencies` and
`penanceSameAsCabalModule`, with a row in `functionality-gap-matrix.json`.

CI builds all checks on Linux and macOS, and all targets in that matrix on Linux, so a new
one needs no change there. `benchmark-matrices` fails if a package has no check, row or
script that builds it.
