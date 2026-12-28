# Penance

Penance is an alpha Haskell build system for Nix. It moves Cabal solving to a
committed lock step, lowers that lock without import from derivation, and
builds local components with explicit package and interface dependency graphs.
Its experimental module backend uses dynamic derivations to narrow rebuilds
beyond package boundaries.

> **Alpha software:** lock and Nix APIs may change without migration support.
> Use it for experiments and evaluation, not production build infrastructure.

## Prerequisites

- Determinate Nix with flakes and the `wasm-builtin` and `ca-derivations`
  experimental features (required)
- GHC 9.12 or 9.14, as selected by the committed lock (tested with 9.12.3 and
  9.14.1)
- `dynamic-derivations` and `recursive-nix` for the module backend

| Nix environment | Available Penance surface |
|---|---|
| Determinate Nix with `wasm-builtin` and `ca-derivations`, IFD disabled | Component packages and development shells |
| The same plus recursive Nix/dynamic derivations | Experimental module mode |

Enable both features in the `nix.conf` of the Nix daemon and of every builder,
then restart the daemon:

```
extra-experimental-features = wasm-builtin ca-derivations
```

## Quick Start

Add Penance as a flake input, expose a project, and commit the generated lock:

```nix
{
  inputs.penance.url = "github:drawnwren/penance";
  inputs.nixpkgs.follows = "penance/nixpkgs";

  outputs = { nixpkgs, penance, ... }:
    let
      systems = [ "aarch64-darwin" "aarch64-linux" "x86_64-darwin" "x86_64-linux" ];
      forAllSystems = nixpkgs.lib.genAttrs systems;
      projectFor = system: penance.lib.${system}.penanceProject {
        src = ./.;
        compiler = "ghc-9.12.3";
        index-state = "2026-04-01T00:00:00Z";
        mode = "component";
        hackageNix = ./nix/penance-hackage;
        includeRepent = true;
      };
    in {
      packages = forAllSystems (system:
        nixpkgs.lib.optionalAttrs (builtins.pathExists ./penance.lock)
          (projectFor system).packages);
      devShells = forAllSystems (system: let
        shells = (projectFor system).devShells;
      in shells.packages // { inherit (shells) default; });
    };
}
```

```sh
nix develop
repent
git add penance.lock nix/penance-hackage
nix build .#my-library  # replace with your Cabal library name
```

`repent` runs Cabal's solver outside Nix evaluation, writes a canonical
`penance.lock`, and generates one hash-pinned Nix expression per locked Hackage
sdist. Expression generation runs concurrently, bounded by the processor count;
use `--jobs N` or `PENANCE_JOBS` to override it. Expressions already present
under their locked package/version/flag filename are reused; pass `--refresh`
to regenerate them deliberately. Bare package constraints in `cabal.project`
are applied to every solver
scope, including setup dependencies and build tools; explicitly scoped
constraints such as `setup.foo` are preserved. The lock holds only what the
solver decided. Modules, options, and conditionals are read from the `.cabal`
file during evaluation, so adding a module or changing a flag such as
`ghc-options` needs no new solve; changing dependencies, components, or versions
fails evaluation until `repent` runs again. Components also
preserve Cabal C sources, include/header settings, compiler options, and native
linker settings. See
[Using `penanceProject`](docs/USING_PENANCE_PROJECT.md) and the
[examples](examples/README.md) for complete flakes.

## Documentation

- [Developer architecture](docs/DEVELOPER_ARCHITECTURE.md)
- [Architecture contract and supported Nix features](docs/ARCHITECTURE.md)
- [Verification and benchmarks](docs/ARCHITECTURE_TESTING.md)
- [Target architecture](docs/NEW_ARCHITECTURE.md)

Run `nix run .#docs` for the navigable mdBook or `nix run .#bench` for the full
comparison suite. Benchmark artifacts default to `.penance/bench-results/`.

## Wasm Provenance

`nix/planner.wasm` is committed because building it during evaluation would be
IFD. `checks.<system>.planner-wasm-provenance` rebuilds it with GHC's wasm32-wasi
backend and byte-compares the result. Regenerate it with:

```sh
nix build .#ghcWasmPlanner -o result-planner
chmod u+w nix/planner.wasm
cp result-planner/planner.wasm nix/planner.wasm
chmod 0555 nix/planner.wasm
nix build .#checks.$(nix eval --raw --impure --expr builtins.currentSystem).planner-wasm-provenance
```

Penance does not yet have a license; all rights are reserved until one is
chosen. Do not redistribute before a LICENSE file lands.
