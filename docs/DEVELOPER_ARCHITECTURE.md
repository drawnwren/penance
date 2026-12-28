# Developer Architecture Overview

This document gives a new developer enough of the Penance model to locate a
piece of data, understand which phase owns it, and follow it to the resulting
Nix derivations. It follows the progression used by the
[haskell.nix developer architecture overview](https://input-output-hk.github.io/haskell.nix/dev/dev-architecture.html):
package descriptions, plans, package sets, and builders. Penance keeps those
concerns, but moves their boundaries.

Penance is alpha software. This page describes both the code that exists in
this checkout and the Penance architecture that the code is converging on. The
status colors are part of the specification; an amber or blue node must not be
read as a production capability.

## Status legend

| Color | Meaning |
|---|---|
| Green | Implemented in the general lock-backed path |
| Amber | Implemented as a prototype, fixture, or specialized path |
| Blue | Planned architecture; no complete implementation yet |
| Gray | External tool, service, or input |
| Red | Explicit fallback, demotion, or unsupported boundary |

```mermaid
flowchart LR
  subgraph Status["Node status"]
    direction LR
    implemented["Implemented"]:::implemented
    partial["Prototype or specialized"]:::partial
    planned["Planned"]:::planned
    external["External"]:::external
    fallback["Fallback or unsupported"]:::fallback
  end

  subgraph Edges["Connections"]
    direction TB
    currentA["Current"]:::implemented --> currentB["dependency or data flow"]:::implemented
    futureA["Planned"]:::planned -.-> futureB["connection"]:::planned
  end

  classDef implemented fill:#d1fae5,stroke:#047857,color:#052e16,stroke-width:2px;
  classDef partial fill:#fef3c7,stroke:#b45309,color:#451a03,stroke-width:2px;
  classDef planned fill:#dbeafe,stroke:#1d4ed8,color:#172554,stroke-width:2px,stroke-dasharray:5 4;
  classDef external fill:#e5e7eb,stroke:#4b5563,color:#111827,stroke-width:1px;
  classDef fallback fill:#fee2e2,stroke:#b91c1c,color:#450a0a,stroke-width:2px;
```

Every Mermaid diagram repeats these definitions so it renders independently.
Arrows show data flow or build dependencies from left to right or top to
bottom. A dashed arrow means a planned connection.

**Jump to:** [whole system](#the-whole-system) | [haskell.nix comparison](#relation-to-haskellnix) |
[project API](#project-api) | [lock](#lock-layer) | [evaluation](#evaluation-and-lowering) |
[static builder](#static-component-builder) | [module backend](#module-dynamic-derivation-backend) |
[Backpack](#backpack) | [development shell](#development-shell) |
[fleet](#cross-builds-and-fleet-layer) | [validation](#validation-architecture) |
[code map](#implementation-map) | [roadmap](#planned-convergence)

## The whole system

Penance divides the work into four timescales:

1. At **commit time**, Cabal information is solved and frozen in
   `penance.lock`.
2. At **Nix evaluation time**, the lock and the `.cabal` files are lowered
   into package attributes and derivations.
3. At **build time**, GHC builds a whole unit or a dynamically discovered
   module graph.
4. At **deployment time**, realized closures are bundled or copied to devices.

```mermaid
flowchart TB
  subgraph Commit["Commit time: describe and freeze"]
    direction LR
    project["cabal.project + .cabal files"]:::external
    lockcli["repent"]:::partial
    lock["penance.lock: solver results"]:::implemented
    project --> lockcli --> lock
  end

  subgraph Eval["Evaluation time: lower"]
    direction LR
    api["penanceProject"]:::implemented
    wasmlower["planner.wasm<br/>Cabal parser + lock lowering"]:::implemented
    nixlower["packageAttrsFromLock"]:::implemented
    lock --> api
    project --> api
    api --> wasmlower --> nixlower
  end

  subgraph Build["Build time: realize"]
    direction LR
    unit["static unit/component builders"]:::implemented
    dyndrv["module dynamic derivations"]:::partial
    backpack["Backpack unit builders"]:::implemented
    nixlower --> unit
    wasmlower --> dyndrv
    nixlower --> backpack
    backpack --> unit
  end

  subgraph Use["Use and deployment"]
    direction LR
    attrs["packages, checks, devShells"]:::implemented
    msc["MSC proof bundle"]:::partial
    warp["warp proof loop"]:::partial
    fleet["signed fleet bundles + device tools"]:::planned
    unit --> attrs
    dyndrv --> attrs
    attrs --> msc --> warp
    warp -.-> fleet
  end

  classDef implemented fill:#d1fae5,stroke:#047857,color:#052e16,stroke-width:2px;
  classDef partial fill:#fef3c7,stroke:#b45309,color:#451a03,stroke-width:2px;
  classDef planned fill:#dbeafe,stroke:#1d4ed8,color:#172554,stroke-width:2px,stroke-dasharray:5 4;
  classDef external fill:#e5e7eb,stroke:#4b5563,color:#111827,stroke-width:1px;
  classDef fallback fill:#fee2e2,stroke:#b91c1c,color:#450a0a,stroke-width:2px;
```

The most important boundary is between the two graph levels:

- The **unit graph** says which components and installed units depend on which
  other units. The target lock knows this graph before Nix evaluates.
- The **module graph** says which source modules inside one eligible local unit
  import each other. Penance discovers this graph during a recursive Nix build.

Dynamic derivations are therefore a build backend beneath lock lowering, not a
replacement for the lock.

## Relation to haskell.nix

haskell.nix generates package descriptions and collects them into a plan and
an `hsPkgs` package set. Its component driver turns each component description
into derivations. Penance's equivalent layers are:

| haskell.nix concept | Penance today | Penance target |
|---|---|---|
| `cabal-to-nix` package expression | `repent` package/component JSON | Cabal-elaborated unit records |
| Cabal or Stackage plan | committed `penance.lock` | per-target, unit-level `penance.lock` |
| `config.packages` | `lock.packages` and `externalUnits` | normalized unit map |
| `config.hsPkgs` | result of `packageAttrsFromLock` | compatibility attrs over unit derivations |
| component driver | `buildLocalComponent` | static unit builder or module planner |
| `shellFor` | `devShellFromLock` | external closure DB plus Backpack projection |

```mermaid
flowchart TB
  subgraph HN["haskell.nix"]
    hsrc["Cabal / Stack input"]:::external --> hplan["plan.nix"]:::external
    hplan --> hpkg["package attrsets"]:::external
    hpkg --> hset["hsPkgs component derivations"]:::external
  end

  subgraph PT["Penance target"]
    psrc["Cabal project"]:::external --> plock["unit-elaborated penance.lock"]:::planned
    plock --> plower["Wasm lowering"]:::planned
    plower --> punits["unit derivation map"]:::planned
    punits --> pcompat["package/component compatibility attrs"]:::planned
  end

  subgraph PC["Penance currently implemented"]
    clock["penance.lock + .cabal files"]:::external --> cwasm["planner.wasm"]:::implemented
    cwasm --> cnix["packageAttrsFromLock"]:::implemented
    cnix --> cbuild["ordinary component derivations"]:::implemented
    cbuild --> cattrs["package + component attrs"]:::implemented
  end

  classDef implemented fill:#d1fae5,stroke:#047857,color:#052e16,stroke-width:2px;
  classDef partial fill:#fef3c7,stroke:#b45309,color:#451a03,stroke-width:2px;
  classDef planned fill:#dbeafe,stroke:#1d4ed8,color:#172554,stroke-width:2px,stroke-dasharray:5 4;
  classDef external fill:#e5e7eb,stroke:#4b5563,color:#111827,stroke-width:1px;
```

The architectural difference is that the target Penance graph is centered on
**Cabal/GHC units**, including Backpack instantiations, rather than using a
package as the irreducible build node.

## Project API

The public library entry point is `penanceProject` in `nix/lib.nix`. It
currently accepts a source tree, compiler, index state, mode, flags, and extra
GHC options. Penance uses `src` exactly as supplied and does not impose a
repository-wide source filter. Callers that want filtering should pass an
already filtered source value, such as one produced by `builtins.path`.

```nix
penanceProject {
  src = builtins.path {
    path = ./project;
    name = "my-project-source";
    filter = path: type: /* project policy */;
  };
  compiler = "ghc-9.12.3";
  index-state = "2026-02-01T00:00:00Z";
  mode = "component"; # or "module"
  ghcOptions = [];
}
```

Its result has this shape:

```text
{
  packages.<package> = <default component> // {
    components.<component> = <derivation>;
    externalUnits = { ... };
  };
  checks = <test and benchmark runs>;
  devShells.default = <aggregate lock-derived shell>;
  devShells.packages.<package> = <package-scoped lock-derived shell>;
  apps = {};
}
```

```mermaid
flowchart LR
  call["penanceProject arguments"]:::external --> wasm["planner.wasm: real Cabal parser"]:::implemented
  lock["penance.lock: solver results"]:::external --> wasm
  cabal[".cabal files + sources"]:::external -->|read on demand| wasm
  wasm --> attrs["packageAttrsFromLock"]:::implemented
  attrs --> packages["packages.<name>.components"]:::implemented
  attrs --> shell["devShells.default"]:::implemented
  attrs --> packageShells["devShells.packages.<name>"]:::implemented
  wasm --> module["module-builder.nix"]:::partial

  classDef implemented fill:#d1fae5,stroke:#047857,color:#052e16,stroke-width:2px;
  classDef partial fill:#fef3c7,stroke:#b45309,color:#451a03,stroke-width:2px;
  classDef planned fill:#dbeafe,stroke:#1d4ed8,color:#172554,stroke-width:2px,stroke-dasharray:5 4;
  classDef external fill:#e5e7eb,stroke:#4b5563,color:#111827,stroke-width:1px;
```

Both modes build from the same lowered project. Without a lock, `packages` is an
error that says to run `repent`.

## Lock layer

### Implemented schema-2 lock

`repent` uses the Cabal library to inspect local package descriptions, invokes
the pinned `cabal-install` executable to produce an elaborated `plan.json`, and
writes canonical JSON with this broad shape:

```text
penance.lock
|-- schema, compiler, indexState
|-- project
|   `-- package paths
|-- packages[]
|   |-- name, version, source path, setup type
|   `-- components[]
|       |-- kind, source dirs, modules, main
|       `-- dependency strings and default extensions
`-- externalUnits[]
    |-- GHC boot packages
    `-- Cabal-solved Hackage packages
```

External versions and dependencies come from Cabal's configured and
pre-existing units. Each entry is keyed by Cabal unit ID and retains its
complete flag assignment, normal and executable dependency edges, component
style, and Backpack instantiations. Repository tarball hashes are converted
from Cabal's `pkg-src-sha256` into Nix SRI hashes. The flake wrapper provides an
immutable, pre-populated Cabal directory, so planning is offline and
constrained by the requested index state.

### Target lock

The target `repent` invokes pinned `cabal-install` and links Cabal, runs the
solver at commit time, and records the elaborated graph for every target.
Evaluation then performs transformation only; it does not interpret Cabal
conditions.

```mermaid
flowchart LR
  project["cabal.project"]:::external --> solver["Cabal solver"]:::planned
  cabal["package.cabal files"]:::external --> solver
  index["pinned index-state"]:::external --> solver
  targets["target toolchain tuples"]:::external --> solver
  solver --> plan["ElaboratedInstallPlan"]:::planned
  plan --> ordinary["ordinary component units"]:::planned
  plan --> indefinite["indefinite Backpack units"]:::implemented
  plan --> inst["Backpack instantiation units"]:::planned
  ordinary --> lock["canonical penance.lock v2"]:::planned
  indefinite --> lock
  inst --> lock
  lock --> lower["evaluation lowerer"]:::planned

  classDef implemented fill:#d1fae5,stroke:#047857,color:#052e16,stroke-width:2px;
  classDef partial fill:#fef3c7,stroke:#b45309,color:#451a03,stroke-width:2px;
  classDef planned fill:#dbeafe,stroke:#1d4ed8,color:#172554,stroke-width:2px,stroke-dasharray:5 4;
  classDef external fill:#e5e7eb,stroke:#4b5563,color:#111827,stroke-width:1px;
```

The target lock owns package versions, flags, source pins, component options,
unit IDs, direct unit edges, Backpack substitutions, selected granularity, and
per-target toolchains. This data belongs in the lock because all of it can be
known before a build starts.

## Evaluation and lowering

`nix/shim.nix` calls `builtins.wasm` with the committed `nix/planner.wasm`,
compiled from Haskell with GHC's `wasm32-wasi` backend. The planner receives the
lock text and a Nix function that returns a project file's text. It then:

1. parses each locked package's `.cabal` file with the Cabal library and
   resolves conditionals with the locked flags, platform, and compiler;
2. refuses the lock if a package's version, components, or dependencies changed
   since the solve;
3. scans module pragmas to decide which components need full dependency code for
   Template Haskell;
4. links Backpack signatures to their locked instantiations; and
5. returns `penance/lowered-lock/2` JSON, which the builders consume.

There is no Nix fallback, and evaluation never builds anything. `repent` runs the
same `lowerProject` natively before writing a lock, so the two cannot disagree
about what a `.cabal` file means. `checks.<system>.lowerer-wasm-provenance`
compares the committed Wasm's output with golden data and proves that a stale
lock is refused.

## Static component builder

`packageAttrsFromLock` is the currently implemented general lowering path. It
selects a compiler package set, constructs known external units, and ties a
recursive component attrset for every local package.

### Libraries

`buildLocalLibrary` builds a derivation with separate `iface` and `out`
outputs, both content-addressed. It compiles the real sources for objects,
then passes the real `.hi` files through `penance-iface-canon`, a GHC-Wasm
program linked against the GHC libraries. wasmtime compiles that program to
machine code once, in its own derivation. Each output has a package database
with only this library:

- `dbIface`, the `iface` output, has interfaces, for downstream compilation.
- `dbFull`, the `out` output, has the code, for Template Haskell and linking.

A user names the database of every library in its closure. One derivation that
merged them would have to be built after each edit, and Nix asks every binary
cache about each build it starts, which can take longer than the build.

A component using Template Haskell compiles against `dbFull` of the libraries
its splices may run, and `dbIface` of the others. `x-splice-depends` names them,
or else `Penance.Splices` finds them: it collects the names in splices, looks up
which imports can provide them, and follows the component's own modules. Where
that is unclear, the component gets the code of every library. A wrong guess
cannot give a stale result, because GHC fails to load code it was not given.

Only a library that `dynamicPackages` selects has a dynamic version, which
takes a second copy of every object. Those are the libraries splices may run,
what those use, and all libraries where something compiles with `-dynamic-too`:
Cabal for a setup script, module mode with splices, and incremental builds.
Programs on Darwin link shared libraries, so there every library has one. On
Linux, `iface` then also holds an empty shared library with the real one's name.
Dependents link it, so GHC can load them for a splice without their depending on
its code. Without a dynamic version, a component's splices run its own modules
from bytecode (`-fprefer-byte-code`), which is quicker than compiling them twice.

The canonicalizer deserializes the complete `ModIface` and preserves the
producer magic, interface version, build way, declarations, exports,
instances, and extension fields. It sets `mi_src_hash` to GHC's `mi_mod_hash`
ABI fingerprint and derives `mi_iface_hash` from that ABI plus the sorted
content-addressed paths of direct dependency interfaces. The dynamic planner
also asks it to remove only the `UsageFile` records for staged
`object-build/` files, because those Template Haskell execution edges already
exist explicitly in the Nix graph. User `addDependentFile` records remain.

With Penance's development flags, body-only edits converge to the same
content-addressed `iface` output. API changes alter the local ABI and propagate
through dependency-interface paths; payload changes such as optimized
unfoldings also remain visible.

```mermaid
flowchart LR
  lock["library component record"]:::partial --> flags["exact package DB + GHC flags"]:::implemented
  src["component source slice"]:::external --> real["ghc --make real sources"]:::implemented
  flags --> real
  real --> archive["out: objects + libHS*.a + full conf"]:::implemented
  real --> rawhi["native GHC .hi"]:::implemented
  ghcwasm["GHC-Wasm + GHC API"]:::implemented --> canon["penance-iface-canon"]:::implemented
  rawhi --> canon
  canon --> iface["iface: canonical .hi + interface conf"]:::implemented
  iface --> dbi["dbIface"]:::implemented
  archive --> dbf["dbFull"]:::implemented
  iface --> dbf
  dbi --> compile["downstream compile"]:::implemented
  dbf --> thlink["TH or downstream link"]:::implemented

  classDef implemented fill:#d1fae5,stroke:#047857,color:#052e16,stroke-width:2px;
  classDef partial fill:#fef3c7,stroke:#b45309,color:#451a03,stroke-width:2px;
  classDef planned fill:#dbeafe,stroke:#1d4ed8,color:#172554,stroke-width:2px,stroke-dasharray:5 4;
  classDef external fill:#e5e7eb,stroke:#4b5563,color:#111827,stroke-width:1px;
```

### Executables, tests, and benchmarks

`buildLocalProgram` separates compilation from linking. Compilation consumes
the `dbIface` of local libraries; linking consumes `dbFull`. A dependency body
edit can therefore preserve the program compile derivation while still
relinking against the changed library. A program that is only `Main` compiles
and links in one derivation. That saves the binary cache lookups of a second
one, at the price of compiling `Main` again after a library body edit.

```mermaid
flowchart LR
  main["main source"]:::external --> compile["CA compile derivation"]:::implemented
  dbi["local library dbIface"]:::implemented --> compile
  compile --> objs["objects + compile metadata"]:::implemented
  objs --> link["CA link derivation"]:::implemented
  dbf["local library dbFull"]:::implemented --> link
  link --> exe["executable + smoke output"]:::implemented

  classDef implemented fill:#d1fae5,stroke:#047857,color:#052e16,stroke-width:2px;
  classDef partial fill:#fef3c7,stroke:#b45309,color:#451a03,stroke-width:2px;
  classDef planned fill:#dbeafe,stroke:#1d4ed8,color:#172554,stroke-width:2px,stroke-dasharray:5 4;
  classDef external fill:#e5e7eb,stroke:#4b5563,color:#111827,stroke-width:1px;
```

Supported general component kinds are library, executable, test suite, and
benchmark, including sublibraries. Foreign libraries remain target work. A
package with a setup script gets one more derivation, which runs it; its results
are inputs of the package's components.

## Module dynamic-derivation backend

`nix/module-builder.nix` builds the programs of a project with `mode = "module"`
this way. Libraries come from the static builder, except that of the program's
own package, which is split up as well. Programs the planner cannot model are
built by the static builder, with a warning.

```mermaid
flowchart TB
  component["eligible local ordinary component"]:::partial --> planner["recursive-Nix planner drv"]:::partial
  planner --> ghcm["ghc -M Makefile"]:::implemented
  ghcm --> parse["GhcMakefile parse + topo sort"]:::implemented
  lock["lowered extensions + source dirs"]:::partial --> classify["module plan + conservative TH class"]:::partial
  parse --> classify
  classify --> addsrc["nix store add-path per source"]:::implemented
  addsrc --> emit["nix derivation add"]:::implemented
  emit --> hi["per-module hi derivation"]:::partial
  emit --> obj["per-module object derivation"]:::partial
  obj --> hi
  wasmcanon["GHC-Wasm interface canonicalizer"]:::implemented --> hi
  hi --> assemble["assemble/link derivation"]:::partial
  obj --> assemble
  assemble --> drvtext["planner text output = root .drv"]:::implemented
  drvtext --> outputof["builtins.outputOf"]:::implemented
  outputof --> result["realized executable"]:::partial
  result -.-> generic["same unit output contract"]:::planned

  classDef implemented fill:#d1fae5,stroke:#047857,color:#052e16,stroke-width:2px;
  classDef partial fill:#fef3c7,stroke:#b45309,color:#451a03,stroke-width:2px;
  classDef planned fill:#dbeafe,stroke:#1d4ed8,color:#172554,stroke-width:2px,stroke-dasharray:5 4;
  classDef external fill:#e5e7eb,stroke:#4b5563,color:#111827,stroke-width:1px;
```

The implementation is split across:

- `planner-bin/src/Penance/GhcMakefile.hs`, which
  handles Makefile continuations, `.hi`/`.hi-boot` edges, topological ordering,
  and cycle or missing-edge failure.
- `planner-bin/src/Penance/ModulePlan.hs`, which adds
  lock extensions and classifies Template Haskell, QuasiQuotes, and `ANN`
  modules as requiring `dbFull`.
- `planner-bin/src/Penance/Dyndrv.hs`, which registers
  content-addressed interface, object, and assembly derivations and writes the
  root `.drv` text.
- `planner-bin/src/IfaceCanonMain.hs`, which deserializes each real native
  interface with the GHC libraries, applies the ABI/dependency fingerprint and
  planner-owned usage policy, and serializes it while preserving the producer
  header.

### Why split each module

For a normal import edge, the importing object derivation depends on the
dependency's `hi` output. The final assembly depends on every `o` output. A
body-only edit rebuilds the changed object's canonicalizer derivation, but its
content-addressed `hi` output converges to the previous path. Importers remain
cached and only assembly reruns.

```mermaid
flowchart LR
  ahs["A.hs"]:::external --> ao
  ao --> araw["A raw .hi"]:::partial
  araw --> acanon["GHC-Wasm canonicalize"]:::implemented
  acanon --> ahi["A canonical hi"]:::partial
  ahi --> bo["B o"]:::partial
  bhs["B.hs"]:::external --> bhi["B hi"]:::partial
  bhs --> bo
  bhi --> co["C o"]:::partial
  chs["C.hs"]:::external --> co
  ao --> link["assemble/link"]:::partial
  bo --> link
  co --> link
  edit["body edit in A"]:::external --> ao

  classDef implemented fill:#d1fae5,stroke:#047857,color:#052e16,stroke-width:2px;
  classDef partial fill:#fef3c7,stroke:#b45309,color:#451a03,stroke-width:2px;
  classDef planned fill:#dbeafe,stroke:#1d4ed8,color:#172554,stroke-width:2px,stroke-dasharray:5 4;
  classDef external fill:#e5e7eb,stroke:#4b5563,color:#111827,stroke-width:1px;
```

Template Haskell edges are intentionally stronger: a module that must execute
dependency code consumes object/full database inputs. `.hs-boot` gets a boot
interface derivation. `alex`, `happy` and `hsc2hs` modules get a derivation each.
Source plugins are not yet general.

## Backpack

The Wasm planner reads signatures and mixins from the `.cabal` file and matches
them to the instantiations Cabal solved. `nix/component-builder.nix` typechecks
an indefinite library once and compiles each instantiation as its own unit:

```mermaid
flowchart LR
  hsig["signature S.hsig"]:::external --> indef["indefinite unit U[S]"]:::implemented
  body["ordinary modules"]:::external --> indef
  implA["implementation unit A"]:::implemented --> instA["U[S=A]"]:::implemented
  implB["implementation unit B"]:::implemented --> instB["U[S=B]"]:::implemented
  indef --> instA
  indef --> instB
  substA["ModuleSubst S -> A.Module"]:::implemented --> instA
  substB["ModuleSubst S -> B.Module"]:::implemented --> instB
  instA --> appA["consumer A"]:::implemented
  instB --> appB["consumer B"]:::implemented
  projection["repent projection for HLS"]:::implemented
  indef --> projection

  classDef implemented fill:#d1fae5,stroke:#047857,color:#052e16,stroke-width:2px;
  classDef partial fill:#fef3c7,stroke:#b45309,color:#451a03,stroke-width:2px;
  classDef planned fill:#dbeafe,stroke:#1d4ed8,color:#172554,stroke-width:2px,stroke-dasharray:5 4;
  classDef external fill:#e5e7eb,stroke:#4b5563,color:#111827,stroke-width:1px;
```

Unit IDs are Cabal's own; see [Backpack](BACKPACK.md) for how the substitutions
are found and what is not supported. Backpack units stay unit-granular; dynamic
module derivations are reserved for ordinary local units.

## Development shell

`devShellFromLock` projects either the whole lock or one selected local package.
A package shell follows local-package dependency edges first, then includes
only the external dependencies needed by that closure. It selects the pinned
GHC package set and includes Cabal and `repent`. Local source packages remain
owned by Cabal, while the Nix package outputs remain separate derivations.

```mermaid
flowchart LR
  lock["packages + externalUnits"]:::implemented --> selected["selected local package"]:::implemented
  selected --> localClosure["local dependency closure"]:::implemented
  localClosure --> externalClosure["required boot + Hackage packages"]:::implemented
  externalClosure --> ghcenv["locked ghcWithPackages environment"]:::implemented
  cabal["cabal-install"]:::external --> packageShell["devShells.packages.<name>"]:::implemented
  repent["repent"]:::implemented --> packageShell
  ghcenv --> packageShell
  local["selected package sources"]:::external --> cabalbuild["cabal build <package>"]:::external
  packageShell --> cabalbuild
  localClosure --> nixbuild["separate package derivations"]:::implemented
  projection["repent projection"]:::implemented --> packageShell
  tools["warp + msc tools"]:::planned -.-> packageShell

  classDef implemented fill:#d1fae5,stroke:#047857,color:#052e16,stroke-width:2px;
  classDef partial fill:#fef3c7,stroke:#b45309,color:#451a03,stroke-width:2px;
  classDef planned fill:#dbeafe,stroke:#1d4ed8,color:#172554,stroke-width:2px,stroke-dasharray:5 4;
  classDef external fill:#e5e7eb,stroke:#4b5563,color:#111827,stroke-width:1px;
```

The package shell exports its package name, relative path, Cabal target, local
closure, and external closure. The aggregate `devShells.default` remains for
project-wide work. `repent projection` writes a copy of a Backpack
project's package descriptions that HLS and `multi-repl` can load; see
[Backpack](BACKPACK.md#hls-and-multi-repl).

## Cross builds and fleet layer

The current flake has a C-language aarch64 ELF probe plus local proof artifacts
for MSC closure metadata and a warp-style service symlink. These establish
benchmark surfaces; they are not the production cross-Haskell or device
deployment system.

```mermaid
flowchart TB
  unit["realized Haskell unit"]:::implemented --> system["NixOS host toplevel"]:::planned
  cross["aarch64 C ELF probe"]:::partial
  builder["aarch64-linux builder VM"]:::planned -.-> system
  cuda["Jetpack / CUDA closure"]:::planned -.-> system
  system --> bundle["msc bundle: binary cache + manifest"]:::planned
  bundle --> verify["msc verify / diff"]:::planned
  bundle --> install["device msc install"]:::planned
  system --> deploy["warp Tier 0 closure-delta deploy"]:::planned
  unit --> swap["warp Tier 1 service swap"]:::planned
  deploy --> device["input-addressed device store"]:::planned
  swap --> device
  install --> device
  proof1["closureInfo + manifest proof"]:::partial -.-> bundle
  proof2["local /run symlink proof"]:::partial -.-> swap

  classDef implemented fill:#d1fae5,stroke:#047857,color:#052e16,stroke-width:2px;
  classDef partial fill:#fef3c7,stroke:#b45309,color:#451a03,stroke-width:2px;
  classDef planned fill:#dbeafe,stroke:#1d4ed8,color:#172554,stroke-width:2px,stroke-dasharray:5 4;
  classDef external fill:#e5e7eb,stroke:#4b5563,color:#111827,stroke-width:1px;
```

Content-addressed outputs, realisations, recursive Nix, and dynamic derivations
remain build-farm concerns. The device-facing boundary contains ordinary,
resolved store paths and requires no experimental Nix features.

## Validation architecture

The test system separates timing comparisons from functionality gaps. This is
important because a fast prototype is not evidence that the target semantics
exist.

```mermaid
flowchart LR
  code["implementation"]:::external --> static["flake checks + static matrix validation"]:::implemented
  code --> phases["phase comparison matrix"]:::implemented
  code --> gaps["functionality gap matrix"]:::implemented
  code --> rebuild["rebuild scenario harness"]:::implemented
  code --> parity["Hackage / Stackage surface parity"]:::partial
  phases --> results["TSV + JSONL + summary.json"]:::implemented
  gaps --> results
  rebuild --> results
  parity --> results
  baseline["haskell.nix baseline"]:::external --> phases
  baseline --> parity
  results --> gate["correctness and speed gates"]:::partial

  classDef implemented fill:#d1fae5,stroke:#047857,color:#052e16,stroke-width:2px;
  classDef partial fill:#fef3c7,stroke:#b45309,color:#451a03,stroke-width:2px;
  classDef planned fill:#dbeafe,stroke:#1d4ed8,color:#172554,stroke-width:2px,stroke-dasharray:5 4;
  classDef external fill:#e5e7eb,stroke:#4b5563,color:#111827,stroke-width:1px;
```

The main entry points are:

```console
nix flake check
nix run .#bench
nix run .#bench-architecture-phases
nix run .#bench-architecture-functionality -- --keep-going
nix run .#bench-dynamic-probes
nix run .#bench-rebuild-scenarios
```

See [Architecture testing](ARCHITECTURE_TESTING.md) for row semantics and
[Benchmarks](BENCHMARKS.md) for result locations and command options.

## Implementation map

| Concern | Primary implementation | Status |
|---|---|---|
| Project API and lock lowering | `nix/lib.nix` | Implemented |
| Local libraries and Backpack units | `nix/component-builder.nix` | Implemented |
| Module mode | `nix/module-builder.nix` | Experimental |
| Wasm invocation | `nix/shim.nix`, `planner-bin/src/WasmBuiltinMain.hs` | Implemented |
| `.cabal` interpretation | `planner-bin/src/Penance/Component.hs` | Implemented, shared by `repent` and Wasm |
| Project lowering | `planner-bin/src/Penance/ProjectLowerer.hs` | Implemented |
| Backpack links | `planner-bin/src/Penance/Backpack.hs` | Implemented |
| Wasm table limit workaround | `nix/tools/split-wasm-table.pl` | Implemented |
| Lock writer | `planner-bin/app/repent/Main.hs`, `planner-bin/src/Penance/Repent/Lock.hs` | Implemented |
| `ghc -M` graph | `planner-bin/src/Penance/GhcMakefile.hs` | Implemented |
| Module classification | `planner-bin/src/Penance/ModulePlan.hs` | Implemented conservative subset |
| Dynamic derivation emission | `planner-bin/src/Penance/Dyndrv.hs` | Experimental, behind `mode = "module"` |
| Interface canonicalizer | `planner-bin/src/IfaceCanonMain.hs` | Implemented GHC-Wasm backend |
| Flake products and proofs | `flake.nix` | Implemented prototype surface |
| Architecture benchmark | `planner-bin/app/architecture-bench/Main.hs` | Implemented |
| Rebuild harness | `planner-bin/app/rebuild-bench/Main.hs` | Implemented |

## Planned convergence

The intended migration preserves one dependency tree while replacing amber
nodes from the roots downward:

1. Select module granularity per unit instead of per project.
2. Give static and module backends the same `iface`/`out` result contract.
3. Build the cross, cache, MSC, and warp layers over those stable unit outputs.

Module granularity can always fall back to unit granularity with the same lock.
Falling back from content to input addressing is not implemented.

## Further reading

- [Architecture](ARCHITECTURE.md) is the concise current contract and gap list.
- [Penance architecture specification](NEW_ARCHITECTURE.md) contains schemas,
  invariants, detailed target behavior, and milestone sequencing.
- [Module backend](MODULE_BACKEND.md) records hard module-planning cases.
- [Backpack](BACKPACK.md) records the Backpack-specific model.
- [Sandstone](https://github.com/obsidiansystems/sandstone) is the closest prior
  art for fine-grained Haskell builds with Nix dynamic derivations.
- [haskell.nix developer architecture](https://input-output-hk.github.io/haskell.nix/dev/dev-architecture.html)
  is the structural reference for this overview.
