# Architecture

How Penance turns a Cabal project into Nix derivations, which rules the code must
keep, and what is still missing. For using Penance, see
[Using `penanceProject`](USING_PENANCE_PROJECT.md).

## Overview

1. **Commit time.** `repent` runs Cabal's solver and writes `penance.lock`, plus
   one hash-pinned Nix expression per Hackage package.
2. **Evaluation.** `nix/planner.wasm` reads the lock and the project's source files
   and returns a lowered project. The builders in `nix/` turn that into derivations.
   Nothing is built, and nothing is solved.
3. **Build.** Each local library or program is a content-addressed derivation. In
   module mode, programs are split into one derivation per module.

```mermaid
flowchart LR
  project["cabal.project + .cabal files"] --> repent --> lock["penance.lock"]
  lock --> wasm["planner.wasm"]
  project --> wasm --> nix["nix/project.nix"]
  nix --> component["component builder"] --> outputs["packages, checks, devShells"]
  nix --> module["module builder"] --> outputs
```

There are two graphs. The **unit graph**, of components, Hackage packages and
Backpack instantiations, is known from the lock. The **module graph** inside a
program is only found during a build, which is why module mode needs dynamic
derivations.

## Rules

1. No import from derivation. Evaluation works with
   `allow-import-from-derivation = false`, so `planner.wasm` is committed.
2. Evaluation never solves. The lock is the only source of versions, flags and
   unit IDs. Everything else comes from the `.cabal` files, and evaluation fails if
   they no longer match the lock.
3. Graph nodes are Cabal units, not packages, with Cabal's own unit IDs.
4. Libraries separate what a compile needs (`iface`) from what linking needs
   (`out`), and every Haskell output is content-addressed.
5. Only modules of local programs, and of their own package's library, use dynamic
   derivations.
6. Planner output is deterministic: sorted maps, canonical JSON, no clocks or host
   names.
7. Module mode is a switch: the same lock always builds in component mode too.

## Lock

`penance.lock` (`penance/lock/3`) holds what the solver decided:

- `compiler`, `platform`, `indexState`, and the hash of a shared package set
- `packages`: each local package's path, version and flags, and for each component
  its unit ID, declared dependencies and resolved external units
- `externalUnits`: each GHC or Hackage unit with its flags, dependencies, source
  hash and expression file
- `instantiatedUnits`: the Backpack instantiations in Cabal's plan

It leaves out modules, options and conditionals, which are read from the `.cabal`
file during evaluation. The declared dependencies are there to detect a stale lock.
`repent` lowers each lock with the code that evaluation uses before writing it.

A lock records the platform that `repent` ran on, and conditionals such as `os(linux)`
are resolved for that platform wherever the lock is used.

## Evaluation

`nix/shim.nix` calls `builtins.wasm` with the lock and a function that returns a
project file's text. The planner is Haskell, built with GHC's `wasm32-wasi` backend.
It:

1. parses each `.cabal` file with the Cabal library, and resolves conditionals with
   the locked flags, platform and compiler;
2. rejects a lock whose versions, components or dependencies are out of date;
3. finds the components that use Template Haskell, and the local libraries that
   their splices may run (`Penance.Splices`);
4. links Backpack signatures to their instantiations;
5. returns `penance/lowered-lock/2`.

Names of packages and the development shells come from the lock alone, without this step.
A stale lock thus stops only builds, and not the shell or `apps.repent` that replace it:
Nix evaluates the names in `packages` to find any output of a flake.

There is no fallback in plain Nix. Nix rejects Wasm modules whose function table has
more than 20,000 entries, and GHC gives almost every code block one, so
`nix/tools/split-wasm-table.pl` moves the excess behind a dispatcher function.

## Component mode

### Libraries

A library is one derivation. It runs `ghc --make`, then rewrites each `.hi` file
with `penance-iface-canon`, so that an edit which does not change the interface
gives the same `iface` output:

- `iface` has the interfaces, and a package database called `dbIface`
- `out` has the archive, and a package database called `dbFull`

Dependents compile against `dbIface` and link against `dbFull`. Each database holds
one library, and users name those of their whole closure. Merging them would take a
derivation that is rebuilt after each edit, and Nix asks every binary cache about
each build, which can take longer than the build itself.

```mermaid
flowchart LR
  src["sources"] --> ghc["ghc --make"]
  ghc --> out["out: archive, dbFull"]
  ghc --> hi["raw .hi"] --> canon["penance-iface-canon"] --> iface["iface: .hi, dbIface"]
  iface --> compile["dependents compile"]
  out --> link["programs link, splices run"]
```

The canonicalizer reads the whole interface with the GHC library. It replaces the
source hash with GHC's ABI hash, and derives the interface hash from that and the
paths of the interfaces it depends on. API changes therefore still reach every
dependent. GHC reads only the interfaces of its own version, so the project's
compiler builds the canonicalizer (`ifaceCanonicalizerFor` in `nix/compiler.nix`). That
takes a few seconds, once per compiler.

### Template Haskell

A component that uses Template Haskell sees `dbFull` of the libraries its splices
may run, and `dbIface` of the others. `x-splice-depends` names them. Without it,
`Penance.Splices` collects the names in splices, looks up which imports can provide
them, and follows the component's own modules. Where that is unclear, the component
gets the code of every library. A wrong guess cannot give a stale result, because
GHC fails to load code it was not given.

On Linux, a library has a dynamic version, which means a second copy of every
object, only if `dynamicPackages` in `nix/libraries.nix` selects it: the libraries that
splices may run, what those use, and all that a component compiled with
`-dynamic-too` imports. On macOS every library has one, because programs link
shared libraries. Components without a dynamic version run their own modules from
bytecode in splices. Their interfaces also keep the Core of every binding
(`-fwrite-if-simplified-core`): with `incrementalFrom`, GHC makes the bytecode of a
reused module from it, since an earlier build has objects but no bytecode. The
canonicalizer removes the Core, so dependents never see it.

A shared library has to name the local libraries it uses, or GHC cannot load it for
a splice. Linking them would make it depend on their code, so `iface` holds a
stand-in with the same name: an empty library on Linux, a `.tbd` text stub on macOS.

GHC loads its plugins like the code of a splice, so a component that uses one counts as
a component with splices. GHC also loads plugins again when it links or runs `ghc -M`,
where they do nothing, and would then need objects made for a shared library. Penance
turns them off there with `-fclear-plugins`.

### Programs

A program's modules compile in one derivation and link in another, so a body edit in
a library only relinks it. A program whose only module is `Main` does both in one.
That saves the cache lookups of a second derivation, but compiles `Main` again after
such an edit.

On Linux, programs and shared libraries are linked with mold, which takes about two
thirds of the time of GHC's default. `-optl-fuse-ld=` in `ghc-options` chooses another
linker. Cross compilers keep their own.

### Hackage packages and setup scripts

Hackage packages go through nixpkgs' Haskell builder and are then sliced into one
package database per unit. A local package with a `configure` script or custom
`Setup.hs` gets one more derivation, which runs the script. Its results are inputs of
the package's components.

## Module mode

`mode = "module"` builds each program from one derivation per module:

- A planner derivation runs `ghc -M` and emits the rest with `nix derivation add`.
- Each module has a derivation for its object, and one that canonicalizes its
  interface if another module imports it. An `.hs-boot` file has only the latter.
- One derivation compiles the program's C sources, and one links the program.

```mermaid
flowchart LR
  planner["planner: ghc -M"] -.emits.-> a["A object"]
  planner -.emits.-> b["B object"]
  a --> ahi["A interface"] --> b
  a --> link
  b --> link --> exe["program"]
```

The library of the program's own package is split up too, if one set of compiler
flags fits both. It stays whole if it or the program uses `mixins` or Backpack, if it
has C sources or native libraries, or if the package has a setup script. All other
libraries are the same derivations as in component mode.

A module that uses Template Haskell, quasi-quotes or `ANN` sees the objects of what
it imports. Every other module sees interfaces only, so a changed body does not
recompile it.

`alex`, `happy` and `hsc2hs` modules are made by one derivation each, before the
planner reads the graph. One derivation makes all `c2hs` modules of a component,
because they read each other. Modules that use Template Haskell, quasi-quotes, `CPP`
or `CApiFFI` are compiled in a copy of the package's non-Haskell files, and recompile
when any of those changes. Other modules see only their own source.

Splices cannot read Haskell files of the package that `extra-source-files` does not
list, which works in component mode.

## Development shells

`devShells.default` has GHC with every external unit of the lock, and `cabal-install`.
`devShells.packages.<name>` has only what that package and its local dependencies
need. `cabal build` in either compiles only local packages.

`repent` writes an `hie.yaml` that makes every component a home unit of one GHC
session. HLS gets the flags from `repent hie`, which makes them from the lock and the
`.cabal` files of that moment. HLS and `multi-repl`
cannot load indefinite Backpack libraries; `repent projection` writes a version of
the project that they can. See [Backpack](BACKPACK.md#hls-and-multi-repl).

## Code map

| Concern | Files |
|---|---|
| The public functions, and how the files below fit together | `nix/lib.nix` |
| `penanceProject`, shared package sets, shells | `nix/project.nix`, `nix/package-set.nix`, `nix/shells.nix` |
| Compilers and the tools built with them | `nix/compiler.nix` |
| Hackage packages | `nix/hackage.nix` |
| Which files and libraries a component sees | `nix/sources.nix`, `nix/libraries.nix` |
| How the fields of a component reach GHC and other tools | `nix/component.nix`, `nix/tools/component.sh` |
| Local libraries and Backpack units | `nix/library-builder.nix` |
| Programs, tests, benchmarks, foreign libraries | `nix/program-builder.nix` |
| Generated modules, setup scripts | `nix/preprocess.nix`, `nix/setup.nix` |
| Module mode | `nix/module-builder.nix`, `Penance/ModulePlan.hs`, `Penance/GhcMakefile.hs`, `Penance/Dyndrv.hs` |
| Wasm call | `nix/shim.nix`, `WasmBuiltinMain.hs` |
| Project lowering, `.cabal` files | `Penance/ProjectLowerer.hs`, `Penance/Component.hs` |
| What runs at compile time: splices, plugins | `Penance/CompileTime.hs`, `Penance/Splices.hs` |
| Backpack links and HLS projection | `Penance/Backpack.hs`, `Penance/Projection.hs` |
| `hie.yaml` | `Penance/Hie.hs` |
| Lock writer | `planner-bin/app/repent/Main.hs`, `Penance/Repent/Lock.hs` |
| Interface canonicalizer | `IfaceCanonMain.hs` |
| Checks, proofs and benchmarks | `nix/harness/`, `planner-bin/app/*-bench/` |

Haskell files are below `planner-bin/src/` unless a path is given.

## Deficiencies and Remediation

| Missing | Consequence | Done when |
|---|---|---|
| `build-type: Hooks` and `Make` | Packages that use them do not build | A fixture with `SetupHooks.hs` matches Cabal's output |
| Module mode per component | A project cannot try it on one program | One lock builds a program in each mode side by side |
| `iface`/`out` split for Hackage packages | A changed Hackage package rebuilds everything that uses it | A body-only patch to one cuts off local compiles |
| Locks for several platforms | A project whose dependencies or modules differ by platform needs a lock for each (`lockFile`) | One lock holds units and flags per target |
| Dynamic derivations on a remote builder | Module mode may fail where builds run on other machines | The probes run in CI on a remote builder |
| Fleet tools | See below | A NixOS VM installs, deploys and swaps with stock Nix |

Rows with status `failing` in `tests/architecture/functionality-gap-matrix.json` are the
parts of this work that have no test yet. IDs in the matrices start with a milestone:

| Prefix | Subject | Prefix | Subject |
|---|---|---|---|
| `M0` | Nix primitives | `M5` | Backpack |
| `M1` | Lock | `M6` | Cross compilation |
| `M2` | Component builds and shells | `M7` | Fleet tools |
| `M3` | Content addressing and caches | `C9` | CI and operations |
| `M4` | Module mode | `HN` | haskell.nix parity |

### Fleet tools

Two tools for embedded NixOS hosts are planned. Neither exists yet:

- `msc` puts the system closures of all hosts in one binary cache with a manifest.
- `warp` deploys to one device: a copy of the changed closure, or a swap of a single
  service that lasts until the next reboot.

Devices should only ever see ordinary store paths, need no experimental Nix features,
and trust signatures made outside any derivation.

The original design, with schemas for these tools, is in Git:
`git show 7bc00c9:docs/NEW_ARCHITECTURE.md`. Where it differs from this page, this
page is right.
