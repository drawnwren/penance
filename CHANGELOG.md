# Changelog

All notable project changes will be recorded here.

## Unreleased

- Added lock-backed component builds with no-IFD evaluation.
- Added GHC-Wasm project normalization and interface canonicalization.
- Added experimental module-granular dynamic derivations.
- Added `repent`, locked Hackage sdist expressions, architecture proofs, and
  haskell.nix comparison benchmarks.
- `repent` now resolves Cabal conditionals with the solved flags, platform, and
  compiler, and records `defaultLanguage`, `ghcOptions`, and `cppOptions`.
  Regenerate existing locks to pick these up.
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
  `-fobject-determinism`, and each series needs its own interface canonicalizer. Change `compiler`, then run `repent`.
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
