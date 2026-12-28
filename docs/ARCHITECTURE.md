# penance Architecture

`penance` is the implementation track for the Penance architecture described in
`docs/NEW_ARCHITECTURE.md`: a haskell.nix replacement for Backpack-heavy,
embedded NixOS monorepos.

This document is intentionally not a copy of the full spec. It records the
target architecture, the current prototype state, the deficiencies we must
close, and the migration plan for getting from here to the Penance design.

## Status

Current status: prototype, not production architecture.

The checkout lowers `penance.lock` and the project's `.cabal` files with a Wasm
planner and builds real component derivations from the result. In place:

- a schema-3 lock that keeps Cabal unit IDs, flags, edges, and Backpack
  instantiations
- content-addressed local components with split `iface`/`out` outputs, including
  sublibraries, layers of indefinite Backpack libraries, their instantiations,
  modules made by `alex`, `happy`, `hsc2hs`, `c2hs` and Cabal, and packages with
  a `configure` script or a custom `Setup.hs`
- hash-pinned Hackage packages, each built whole and sliced into per-unit
  package databases
- experimental module mode through `penanceProject`: one derivation per module
  for programs, with other libraries as dependencies
- lock-derived development shells, and `repent projection` for Backpack projects
  in HLS and `multi-repl`

Not in place:

- per-unit choice between module and component mode
- foreign libraries, and `build-type: Hooks` or `Make`
- production MSC bundles and an SSH-backed warp loop; the architecture suite
  exercises file-cache bundle and local hot-swap targets

Stack project translation is not part of the Penance product target. Cabal is
the solver of record because the target architecture depends on Backpack-aware
unit planning, and Stack does not model the Backpack semantics this project
needs to preserve.

The target architecture below supersedes the prototype where they conflict.

## Target Invariants

Every implementation change must preserve these rules.

1. No import-from-derivation. `nix flake check` must pass with
   `allow-import-from-derivation = false`.
2. The committed lockfile is the source of truth. Nix evaluation must not solve
   dependencies, interpret Cabal semantics, or discover dependency edges by
   reading `.cabal` files.
3. Build graph nodes are Cabal/GHC units, not packages. Units include ordinary
   components, indefinite Backpack libraries, and fully instantiated Backpack
   libraries.
4. Haskell derivations split compile-time
   interfaces from runtime/link outputs:
   - `iface`: `.hi`/`.hie` plus package confs that reference only interface
     paths
   - `out`: objects, libraries, executables, and full package confs
5. Dynamic derivations are used only where the graph is not known at lock time:
   the module DAG inside eligible local units. Hackage units and Backpack units
   remain unit-level derivations.
   Haskell outputs are content-addressed in both modes.
6. Devices see only input-addressed, realized store paths. CA derivations,
   dynamic derivations, and realisations are build-farm concerns.
7. Planner output is deterministic: sorted maps, canonical JSON, no clocks,
   hostnames, or ambient environment.
8. Experimental features have kill switches using the same lockfile. Today that
   is `mode = "module" | "component"` for a whole project. There is no switch
   back to input-addressed outputs: component builds need `ca-derivations`.
9. Secrets never enter derivations. Bundle signing is a CI/post-build operation.
10. Haskell sources are minimal filesets. Large non-Haskell trees, including
    VHDL, must not enter Haskell derivation inputs.

## Architecture

### 1. Lock Layer

`repent` is a Haskell CLI that invokes pinned `cabal-install` and links the
`Cabal` library. It runs the Cabal solver at commit time, converts the resulting
`plan.json`, and writes canonical schema-3 JSON to `penance.lock`. Every
configured unit is retained by unit ID with its complete flags, dependency
edges, and Backpack instantiation metadata.

The lock contains, per target platform:

- package name, version, flags, components, and source pins
- the declared dependencies the solver saw, to detect a stale lock
- stable Cabal-compatible unit IDs
- direct build, exe, and setup dependencies as unit IDs
- Backpack kind: `ordinary`, `indefinite`, or `instantiation`
- Backpack substitutions as `{ SigName: { unit, module } }`
- per-unit granularity selection
- per-target toolchain tuple, including GHC, LLVM, and CUDA metadata where
  applicable

The lock does not repeat what a `.cabal` file says on its own: modules, options,
and conditionals are read during evaluation. `repent` lowers each lock before
writing it, with the same code evaluation uses.

### 2. Eval Layer

`nix/planner.wasm` lowers the project through `builtins.wasm`, which is a hard
requirement; there is no pure-Nix fallback. It parses each `.cabal` file with the
Cabal library, resolves conditionals with the locked flags, platform, and
compiler, and refuses a lock whose dependencies, components, or versions no
longer match. It reads files through a Nix function, so nothing is built during
evaluation. The result goes straight to the builders in `nix/lib.nix`.

The flake surface should expose:

- `packages.<system>.<name>` for local package defaults
- `packages.<system>."<pkg>:<ctype>:<cname>"` for component compatibility
- `devShells.<system>.default`
- `devShells.<system>.<name>` for package-scoped development
- `legacyPackages.<system>.penance.{units,pkgdbs,toolchains,projection}`
- `lib.overlay`
- `apps.<system>.{warp,msc,repent}`

`Penance.Component` is the only interpretation of local packages; `repent` and
the Wasm planner share it.

The committed module is built with GHC's `wasm32-wasi` backend as an ordinary
WASI command module. Determinate Nix detects its `wasi_snapshot_preview1`
imports, passes the input value ID in `argv[1]`, runs `_start`, and receives the
result through the `env.return_to_nix` host import. This evaluator path does not
use a browser, reactor mode, or the JavaScript FFI.

Nix rejects modules whose function table has more than 20,000 entries, and GHC
gives almost every code block one. `nix/tools/split-wasm-table.pl` moves the
excess behind a dispatcher function.

### 3. Build Layer

The build layer has two paths with the same output contract.

Unit builder:

- builds any unit as one derivation
- is the fallback for all units
- is the only path for Hackage and Backpack units
- calls GHC and `ghc-pkg` directly for local units, with Cabal's unit IDs;
  Hackage packages go through nixpkgs' Haskell builder
- passes `-instantiated-with` for Backpack instantiations
- emits `iface` and `out` outputs for local units; it builds real native
  interfaces and canonicalizes them with the shared GHC-Wasm tool

Module planner:

- applies only to local, ordinary programs of a project with `mode = "module"`,
  and the library of the same package
- is itself a planner derivation requiring `recursive-nix`
- discovers the module DAG at build time
- emits a real object derivation and a GHC-Wasm interface-canonicalizer
  derivation per needed module with `nix derivation add`
- emits a derivation that links the program
- is consumed through `builtins.outputOf`

The module planner starts with the Penance mechanism: `ghc -M` against the
unit's package DB, conservative Template Haskell classification, per-file CA
source paths, and deterministic JSON derivation emission; see
[Module backend](MODULE_BACKEND.md).

### 4. Backpack Model

Backpack is first-class. Indefinite libraries and instantiations are lock nodes,
not decorations on packages.

- Indefinite units typecheck signatures and modules and produce interface
  artifacts.
- Instantiation units compile with a concrete module substitution and depend on
  the indefinite source plus implementation unit interfaces.
- Implementation body edits should not rebuild instantiations when exported
  interfaces are unchanged.
- Signature edits should rebuild the indefinite unit and its instantiations.
- The HLS workflow for indefinite units uses a generated projection with one
  ordinary package per instantiation, while CI keeps the real indefinite typecheck honest.

Cabal is the source of truth for unit IDs. Its `plan.json` does not list
substitutions, so Penance derives them from `mixins` and accepts one only if
Cabal's own hash of it is a unit in the plan. See [Backpack](BACKPACK.md).

### 5. Dev Shell

`nix develop` currently consumes the benchmark fixture's lock-derived project
shell for pinned GHC, Cabal, and external package DBs. The target shell also
includes HLS, `warp`, and `msc`.

The current shell uses a composed package DB for external dependencies so
`cabal build all` compiles only local packages. Backpack-heavy development uses
a generated projection project for HLS and `multi-repl`, since the ecosystem
does not load indefinite units directly.

### 6. Fleet Layer

The fleet layer has two tools.

`msc` builds every host's `config.system.build.toplevel` and writes a standard
binary-cache directory containing the union of host closures plus
`manifest.json`. Devices install from this bundle with ordinary `nix copy` and
`switch-to-configuration`; they do not need experimental Nix features.

`warp` is the development loop:

- Tier 0 builds a host toplevel, copies the closure delta over `ssh-ng`, and
  runs `switch-to-configuration test`.
- Tier 1 hot-swaps a managed service executable through a `/run` overlay,
  restarts that service, and records taint state until reconciliation.

These tools are outside the current prototype and should be implemented only
after the static unit builder path is working.

## Deficiencies and Remediation

| Deficiency | Consequence | Remedy | Exit criterion |
|---|---|---|---|
| `build-type: Hooks` and `Make` are rejected | Packages that use them do not build | Generate the setup program that Cabal would | A fixture with `SetupHooks.hs` matches Cabal's output |
| Module mode is chosen per project | A project cannot try it on one program | A per-component `granularity` | One lock builds a program in each mode side by side |
| Hackage packages have no `iface`/`out` split | A changed Hackage package rebuilds everything that uses it, even if its interface did not change | Split the external slices | A body-only patch to a Hackage package cuts off local compiles |
| No device boundary tools | Embedded iteration still requires ad hoc deploys | Add `msc`, `warp`, and `devOverlay` after unit builder | VM install/deploy/swap tests pass with no experimental features on device |
| Probes run only by hand | Nix upgrades can silently break primitives | Run the dynamic-derivation probes in CI on every Nix bump, and on a remote builder | P1-P7 probe suite is green on dev box, CI, and remote builder |

## Implementation Plan

1. M0: pin Determinate Nix and add primitive probes for JSON derivation add,
   text-hash planner output, `builtins.outputOf`, recursive-nix `add-path`,
   CA interface cutoff, remote builders, and planner determinism.
2. M1: implement `repent` for ordinary units, including `--check`,
   canonical lock output, source pins, and golden tests.
3. M2: implement Wasm lowering, static unit builder, `dbIface`/`dbFull`,
   initial dev shell, and the input-addressed kill-switch baseline.
4. M3: enable content addressing, harden `.hi` determinism, verify Cachix or
   implement cache-anchor fallback.
5. M4: implement module-granular dynamic derivations behind per-unit opt-in,
   then broaden only after cutoff tests are stable.
6. M5: implement first-class Backpack locking, unit building, instantiation
   rebuild tests, and HLS projection.
7. M6: add per-target toolchains and aarch64-linux builder support, preferring
   native Linux builder VMs for Jetson over GHC cross compilation.
8. M7: implement `msc`, `warp`, `devOverlay`, VM tests, and bench-device
   latency tracking.
9. M8: migrate real users from haskell.nix, keep the old lane for two release
   trains, then remove it once parity and rollback paths are proven.

M2 is the first shippable product: fast eval, lock-driven static builds, and
ABI-level rebuild cutoff. M4 and later improve inner-loop speed but must remain
behind kill switches.

## Required Nix Configuration

Build farm machines, CI runners, and development boxes need pinned Determinate
Nix with these features:

```conf
extra-experimental-features = nix-command flakes ca-derivations dynamic-derivations recursive-nix wasm-builtin parallel-eval
lazy-trees = true
eval-cores = 0
system-features = nixos-test benchmark big-parallel kvm recursive-nix uid-range
```

`wasm-builtin` is required for eval-time lowering. `dynamic-derivations` and
`recursive-nix` are required for the module planner. `ca-derivations` is
required for the final Haskell derivations. `parallel-eval` and lazy trees are
performance features, not semantic dependencies.

Devices use stock Nix with trusted public keys only. They must not require CA,
dynamic derivations, recursive-nix, or Wasm.

## Bootstrap Rule

Eval-time Wasm artifacts must be committed. Building the Wasm blob during the
same evaluation would reintroduce IFD in disguise.

The artifact is `nix/planner.wasm`. Build it out of band, commit it, and let
evaluation read that file directly:

```sh
nix build .#ghcWasmPlanner -o result-ghc-wasm-planner
chmod u+w nix/planner.wasm
cp result-ghc-wasm-planner/planner.wasm nix/planner.wasm
chmod 0555 nix/planner.wasm
```

## Validation

The existing checks remain:

- `checks.<system>.lowerer-wasm-provenance`
- `checks.<system>.bench-surface-parity`
- `checks.<system>.nix-format`
- `checks.<system>.haskell-nix-baseline-static`
- `checks.<system>.architecture-functionality-static`

The architecture phase benchmark is:

- `nix run .#bench-architecture-phases`

The haskell.nix advertised-baseline coverage benchmark is:

- `nix run .#bench-haskell-nix-baseline -- --keep-going`

The required architecture functionality gap benchmark is:

- `nix run .#bench-architecture-functionality -- --keep-going`

The dynamic-derivation primitive probe benchmark is:

- `nix run .#bench-dynamic-probes`

The phase benchmark reads `tests/architecture/phase-matrix.json` and records
eval plus `nix build` timings for penance and haskell.nix phase targets. Rows
marked `comparison` are equivalent real builds. Rows marked `failing` are
unfinished or broken required comparisons; there is no separate future-work
state.

The baseline benchmark reads
`tests/architecture/haskell-nix-baseline-matrix.json`. It intentionally keeps
missing haskell.nix parity features as `failing` rows so they remain visible in
CI and benchmark output.

The functionality benchmark reads
`tests/architecture/functionality-gap-matrix.json`. It keeps required
architecture work visible as failing rows until a real proof target exists, and
converted rows stay there as comparison rows. The dynamic-probes runner now
covers the M0 P2/P3 text-hash planner and `builtins.outputOf` chain, the P4
recursive-nix `add-path` probe, the P5 local content-addressed cutoff toy, the
P7 salted planner determinism comparison, the M2 `dbIface`/`dbFull` cutoff
matrix for the lock-built benchmark library and executable consumer, and the M3
`.hi` determinism soak. The `M4-dynamic-derivation-emission` row now builds the
real benchmark dyndrv emission proof. `M4-module-cutoff-30` builds the committed
thirty-module dyndrv fixture against a haskell.nix build of the same executable,
while rebuild-scenarios enforce the body/edit/no-op exact event sets.
`M4-module-dependencies` covers Hackage, local, and sublibrary dependencies, and
`M5-backpack-rebuild-matrix` the rebuild scope of Backpack edits.
`M4-hs-boot-th-classification` proves hs-boot ordering and Template Haskell
`dbFull` classification through the module planner, with a rebuild-scenarios row
covering the splice dependency body-edit cutoff. The P6 remote-builder probe
stays visible as a functionality gap.

They must be hardened by architecture-gating tests before cutover:

- full lock determinism beyond the benchmark `repent --check`
- MSC install in a VM with no experimental features beyond the current
  file-cache bundle target
- warp Tier 0 and Tier 1 VM tests beyond the current local hot-swap target
- the cache-anchor kill switch
