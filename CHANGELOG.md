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
  off. HLS notices new modules and other changes to `.cabal` files by itself.
- Development shells no longer contain a second build of a Hackage package with an
  internal sublibrary, such as `attoparsec`, and of what it depends on. HLS and GHC
  could pick the wrong one and report missing instances.
- HLS no longer reports the modules of such a package as hidden.
- Development shells and `nix run .#repent` work when `penance.lock` is out of date or
  from another version of Penance. Before, both stopped with the advice to run `repent`.
- `incrementalFrom` no longer compiles a dynamic version of every module, which cost
  most of what it saved.
- Programs and shared libraries are linked with mold on Linux.
- Each library is registered by one call of `ghc-pkg` per package database instead of
  three, and the ids of GHC's own libraries are looked up once per compiler.
- A sublibrary can use the main library of its package. Programs that used such a
  sublibrary failed to compile.
- `cxx-sources`, `asm-sources`, `cmm-sources`, `pkgconfig-depends`, `hsc2hs-options`,
  `extra-ghci-libraries` and the options for these languages work. Before, Penance
  silently ignored them. It refuses components that use one of the five fields it
  cannot follow.
- C code can include the headers of the packages its component uses, and the `_stub.h`
  files of its `foreign export`s. Either failed to compile before.
- `.hsc` and `.chs` files see the macros `MIN_VERSION_*`, `__GLASGOW_HASKELL__` and
  `*_HOST_OS`, and the headers of dependencies. Before, a test such as
  `#if __GLASGOW_HASKELL__ >= 900` silently gave the wrong result.
- A library with `include-dirs` no longer causes rebuilds after every edit to one of its
  modules.
- In module mode, a project can choose its own linker with `-optl-fuse-ld=`.
- `buildInputs` brings `pkg-config`, also for `nix run .#repent`.
- `repent projection` keeps the settings that follow a comment in a list of `packages`.
- `nix run .#bench` shows the total time of each workflow, where it showed the number of
  the repeat.
- GHC plugins from local packages work. Before, Penance did not see that the component
  runs them, and the build failed.
- `repent` warns about settings in `cabal.project` that the builds do not apply, such as
  `optimization`. Before, they had no effect and nothing said so.
- `repent --package-set-out` refuses a package from two different sources. The check for
  this never found any.
- Removed the app `bench-vs-haskell-nix`, which repeated `bench-architecture-phases` and
  succeeded even when a build failed.
- Removed the app `bench-haskell-nix-baseline`; `bench-architecture-phases` has its rows.
  The rows `M0-primitives`, `M7-msc` and `M7-warp` are gone, since both sides ran the same
  code of Nixpkgs. `bench-dynamic-probes` still tests the Nix primitives.
- Benchmark results have the columns `status`, `wall_ms` and `built` everywhere, and
  medians are real medians. `bench-dynamic-probes` writes `metrics.tsv` instead of
  `summary.json`.
- `bench-stackage-package` no longer builds all build inputs of haskell.nix's packages,
  down to the bootstrap tools.
- The checks `architecture-suite-static`, `haskell-nix-baseline-static` and
  `architecture-functionality-static` are now one, `benchmark-matrices`, which also
  checks that every target exists, and that something builds every package.
- CI builds every check of the flake instead of a list, which had left out 12, and builds
  the proofs of module mode.
- Removed the outputs `penanceBenchComponent` and `penanceBenchModule`, which were other
  names of `penanceBenchViaLock` and `penanceBenchDyndrv`, and a few that only other
  outputs use.
- With a module in several `hs-source-dirs`, Penance compiles the one in the first
  directory, as Cabal does. Before, it silently took the first in alphabetical order.
- `default-extensions` apply in the order written, and the old `extensions` field is no
  longer ignored.
- A shared package set can contain relaxed bounds. Before, Nix rejected every lock that
  used one; run `repent` again to correct the hash in the lock.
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
