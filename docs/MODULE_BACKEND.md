# Module Backend

`mode = "module"` builds each program from one content-addressed derivation per
module. It is experimental, and needs `dynamic-derivations` and `recursive-nix`
on the evaluator and builders. See
[Using `penanceProject`](USING_PENANCE_PROJECT.md#module-mode) for how to use it.

## Graph Shape

- A planner derivation runs `ghc -M` on the program and emits the rest with
  `nix derivation add`.
- Each module has a derivation for its object, and one that canonicalizes its
  interface if another module imports it. An `.hs-boot` file has only the latter.
- One derivation links the program.

The library of the program's own package is split up too, if one set of compiler
flags fits both. All other libraries are the same derivations as in component
mode.

The own library stays whole if it or the program uses `mixins` or Backpack, if it
has C sources or native libraries, or if the package has a setup script.

A module that may run code at compile time, because it uses Template Haskell,
quasi-quotes or `ANN`, sees the objects of what it imports. Every other module
sees interfaces only, of modules and libraries alike, so a changed body does not
recompile it. `penanceModuleDependencies` and the rebuild scenarios check this.

## C Code and Native Inputs

One derivation compiles the program's C sources, and only the link step uses it.
The project's `buildInputs` and `nativeBuildInputs` are inputs of every module.

## Generated Modules and Other Files

`alex`, `happy` and `hsc2hs` modules are made by one derivation each, in both
modes, before the planner reads the graph. An edit to a parser that keeps its
interface recompiles only the parser. One derivation makes all `c2hs` modules of
a component, because they read each other. `Paths_` and `PackageInfo_` modules
come from the planner.

Modules that use Template Haskell, quasi-quotes, `CPP` or `CApiFFI` are compiled
in a copy of the package's other files: what is not Haskell in its source and
include directories, and, if the component uses Template Haskell, the
`extra-source-files` and `data-files`. They are recompiled when any of those
changes. Other modules see only their own source.

`penanceGeneratedModulesDyndrv` and `penanceCustomSetupDyndrv` check this.

## Not Handled

- `build-type: Hooks` and `Make`, in component mode too
- splices that read Haskell files of the package that `extra-source-files` does
  not list, which works in component mode
