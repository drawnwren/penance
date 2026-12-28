# Backpack Model

`penance` follows GHC and Cabal's Backpack model directly.

- An indefinite unit is a component with required signatures.
- A hole is a signature module name that must be supplied by an instantiation.
- An instantiation maps each hole to a concrete `(UnitId, ModuleName)` provider.
- A definite unit-id is Cabal/GHC's hash for an indefinite unit plus its instantiation.
- Mixin linking is Cabal's resolution of `mixins:` into concrete hole mappings.

Cabal's `plan.json` lists each instantiated unit but not what fills its holes.
Penance derives the assignment from the consumer's `mixins`, computes the
unit-id with Cabal's own hash, and fails if that unit is not in the plan.

## What Component Mode Builds

- an indefinite library is typechecked with `-fno-code`, and its signature
  interfaces are registered as an indefinite unit
- each instantiation is compiled once under its full unit-id, against the
  implementations that fill its holes
- a consumer sees modules under the names its `mixins` give them

`penanceBackpackInstances` builds and runs two programs that instantiate one
library differently.

## What `mixins` Can Say

One program can use a library twice, with different implementations:

```cabal
mixins:
  bytestring (Data.ByteString.Char8 as Strict, Data.ByteString.Lazy.Char8 as Lazy),
  my-lib:greeting (Greeting as Greeting.Strict) requires (Str as Strict),
  my-lib:greeting (Greeting as Greeting.Lazy) requires (Str as Lazy)
```

- `requires` names the module that fills a signature. A signature it does not
  mention is filled by a module of its own name.
- Implementations may come from this project, from Hackage, or from GHC's own
  packages. The lock does not list the modules of outside packages, so Penance
  tries each direct dependency until the unit-id matches the plan. If it reports
  that it cannot tell, name the module in `mixins`, as `bytestring` does above.
- One indefinite library can use another. It passes on every signature that it
  does not fill, whether or not it declares that signature itself. Signatures of
  the same name are merged.
- A module of an instantiated library can fill a signature of another one.
- Renaming and `hiding` also work for ordinary dependencies, for example
  `base hiding (Prelude)`.

`checks.<system>.backpack-mixins` and `backpack-layers` build and run all of
these.

Cabal rejects these, and so does Penance:

- two libraries that fill each other's signatures
- `requires hiding`

When an indefinite library itself fills a signature of another one with a module
from outside the project, it has to name that module in `mixins`. Otherwise the
signature is passed on to its users.

Module mode splits up programs that use `mixins` or Backpack too. Their
libraries, and the package's own, are built as in component mode.

## What an Edit Rebuilds

`checks.<system>.backpack-rebuild-matrix` edits a library with two
implementations and compares every output:

| Edit | Rebuilt |
|---|---|
| Body of an implementation | that implementation, and linking |
| Interface of an implementation | also the instantiation that uses it |
| Signature | the indefinite library and all its instantiations |

An implementation's interface also records which modules of other packages it
uses. A body edit that starts using a new one therefore counts as an interface
edit. This holds for every library, not just Backpack ones.

## HLS and multi-repl

HLS and `cabal repl --enable-multi-repl` cannot load indefinite libraries. In the
development shell, this writes a version of the project that they can load:

```sh
repent projection
cabal repl --enable-multi-repl --project-file=cabal.project.projection all
```

It writes `cabal.project.projection`, `hie.yaml`, and `dist-penance/projection`,
which belong in `.gitignore`. It refuses to replace an `hie.yaml` of your own.
Run it again after changing a `.cabal` file. Editors use it through `hie.yaml`.

Each component becomes a package, and an indefinite library becomes one package
for each instantiation. They compile your source files, not copies, so edits and
jumps to definitions work as usual. The differences from a real build are:

- Code sees everything an implementation exports, not only what the signature
  promises. `nix build` still checks the signature.
- HLS shows an indefinite library with one of its instantiations.
- A library that nothing in the project instantiates is left out, with a message.
- Splices that read files by relative path do not find them.

`checks.<system>.backpack-projection` builds two projections with Cabal, loads
them in `multi-repl`, and checks their sources with HLS.

## Worked Example

Suppose `abstract-map` exposes:

```cabal
library
  exposed-modules: UsesMap
  signatures: Data.MyAbstractMap
```

Two consumers instantiate the hole:

```cabal
mixins:
  intmap-impl (Data.IntMapImpl as Data.MyAbstractMap)
```

```cabal
mixins:
  hashmap-impl (Data.HashMapImpl as Data.MyAbstractMap)
```

Cabal/GHC computes two distinct definite unit-ids. `penance` reuses those unit-ids verbatim and emits separate instantiation graphs. If `Data.IntMapImpl` changes its exported interface, only the `intmap-impl` instantiation and its downstream consumers rebuild.
