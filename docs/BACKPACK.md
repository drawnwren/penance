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
- a consumer sees implementation modules under the names its `mixins` give them

`penanceBackpackInstances` builds and runs two programs that instantiate one
library differently.

Not supported yet, and rejected with an error:

- an indefinite library that depends on another indefinite library
- `requires` renaming in `mixins`
- renaming the modules of an indefinite library
- a hole filled by a Hackage package
- Backpack in module mode

Implementation modules are compiled once per distinct instantiation because object code and interfaces depend on hole resolution.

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

Merging one signature from several indefinite dependencies is not supported.
