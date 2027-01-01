# Changelog

All notable project changes will be recorded here.

## Unreleased

- Faster edits and builds in component mode: package databases are no longer
  merged in derivations of their own, a program that is only `Main` compiles and
  links in one, and the interface canonicalizer is a native program.
- The project's own GHC now compiles the interface canonicalizer, instead of Penance
  shipping a Wasm file per GHC series. The outputs `ghcWasmIfaceCanonicalizer` and
  `ghcWasmIfaceCanonicalizerBuilt` are gone.
- Penance finds the local libraries that splices run, so most components that use
  Template Haskell no longer recompile when the code of a library changes.
  `x-splice-depends` still overrides it.
- Libraries are compiled only once unless a splice runs them, and GHC gets more
  memory. `lib` outputs no longer always contain a shared library.
- `repent` writes an `hie.yaml`, so that HLS loads local packages from source instead
  of having Cabal compile them first. It never replaces your own; `--no-hie` turns it
  off.
- `tools.haskell-language-server` no longer puts a GHC without the project's packages on
  the `PATH` of shells that include it.
- `penanceProject` takes `overrides`, for example to patch a Hackage package for a new
  GHC. Before, this needed a shared package set. `repent` solves with the patched
  `.cabal` file, so a patch can change dependencies.
- `apps.repent` runs `repent` for a project, even if its lock is out of date.
- Sublibraries and programs of Hackage packages that nothing uses, such as the
  benchmarks of `vector`, are no longer built if they need more packages. Those came from
  Nixpkgs, and could bring a second build of a locked package.
- `foreign-library` components build, including `standalone` ones.
- Added lock-backed component builds with no-IFD evaluation.
- Added project normalization in Wasm, and interface canonicalization.
- Added experimental module-granular dynamic derivations.
- Added `repent`, locked Hackage sdist expressions, architecture proofs, and
  haskell.nix comparison benchmarks.
- Fixed `cabal.project` parsing of colon-free sections, unspaced constraints,
  and values containing `--`.
- Native libraries that share a name with a Haskell package, such as `libpq` and
  `zlib`, are no longer shadowed in locked Hackage expressions.
- Module-mode compiles now receive transitive dependency interfaces.
- **Breaking:** evaluation now requires `builtins.wasm`. The committed Wasm
  planner reads `.cabal` files with the real Cabal library; the Nix lowerer, the
  Nix and Haskell `.cabal` scanners, and the JSON-only graph planner are gone,
  with `drvGraph`, `checks.planner`, `capabilities.wasmPlanner`, `lowerLock`, and
  the `flags` and `cabalProject` arguments.
- **Breaking:** `penance.lock` is now `penance/lock/3` and holds only solver
  results. Run `repent` to regenerate older locks. Adding modules or changing
  build options no longer needs a new solve.
- A project without a lock is now an error instead of a placeholder build.
- `repent` locks Backpack projects, which failed with "multiple local units", and
  component mode builds them: local sublibraries, `mixins` renaming, and one
  build per instantiation.
- `mode = "module"` builds programs through `penanceProject`. Added
  `compilerPackages` for cross compilers.
- Added `nix run .#bench-workflows`, which times developer edits on a
  120-module project against haskell.nix and cabal. The speed gate now uses it;
  before, it timed targets that were already in the store.
- haskell.nix comparison rows build the same thing at the same optimization level
  on both sides.
- Scoped `allow-newer` entries (`package:dependency`) now carry from the solve
  into the lock and the locked build. Previously they were ignored after solving.
  Wider scopes and `allow-older` are now errors.
- **Breaking:** Penance needs GHC 9.12 or 9.14. Older releases lack
  `-fobject-determinism`, and the interface canonicalizer supports only these series. Change `compiler`, then run `repent`.
- Backpack: `requires` renaming, renamed modules of indefinite libraries, several
  instantiations in one component, and signatures implemented by Hackage or GHC
  packages. Indefinite sublibraries now build too.
- Backpack: indefinite libraries can use other indefinite libraries, merge their
  signatures, and fill them with modules of instantiated libraries.
- `repent projection` writes a version of a Backpack project that HLS and
  `cabal repl --enable-multi-repl` can load.
- The reproducibility benchmark builds content-addressed outputs a second time and
  compares them. `nix build --rebuild` could not check them. Closure sizes in
  benchmark results are no longer always 0.
- Packages with `build-type: Configure` or `Custom` build in both modes. Their
  locks need a new `repent`.
- `Paths_` and `PackageInfo_` modules build in both modes.
- Modules made by `alex`, `happy`, `hsc2hs` and `c2hs` build in both modes. Splices can
  read `extra-source-files` and `data-files`, and module mode supports headers.
- `mixins` of Hackage, GHC, and other local packages now take effect, including
  `hiding`. They were silently ignored.
- A component that depends on both a local package's library and one of its
  sublibraries no longer sees just one of them.
- Module mode accepts packages below the project root, Hackage and local
  dependencies, sublibraries, and libraries with other compiler settings.
  C sources, native libraries, `mixins`, Backpack, and the project's native and
  runtime inputs work too.
- Component builds compile modules in parallel, up to `NIX_BUILD_CORES`, with
  identical output at any core count.
- **Breaking:** every Haskell output is content-addressed, so the Nix daemon and
  builders need `ca-derivations`. The `contentAddressed` argument is gone.
- Added `x-splice-depends`, which names the local libraries that a
  component's splices run, so that changes to the code of others do not recompile it.
- Fixed splices that run a local library which uses another local library; they
  failed with an undefined symbol on Linux.
- Added `incrementalFrom`, which starts each component from an earlier build so
  GHC recompiles only the modules that changed.
