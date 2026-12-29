# Penance

Penance is an alpha Haskell build system for Nix. It moves Cabal solving to a
committed lock step, lowers that lock without import from derivation, and
builds local libraries so that an edit which keeps an interface does not recompile
what depends on it. Its experimental module mode builds programs from one
derivation per module.

> **Alpha software:** lock and Nix APIs may change without migration support.
> Use it for experiments and evaluation, not production build infrastructure.

## Prerequisites

- Determinate Nix with flakes and the `wasm-builtin` and `ca-derivations`
  experimental features
- GHC 9.12 or 9.14, as selected by the committed lock (tested with 9.12.3 and
  9.14.1)
- `dynamic-derivations` and `recursive-nix`, only for the experimental module mode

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

`repent` runs Cabal's solver and writes `penance.lock`, plus one hash-pinned Nix
expression per Hackage package. Run it again after changing dependencies, components
or versions; evaluation fails until you do. Modules and options are read from the
`.cabal` files, so changing those needs no new solve.

## Documentation

- [Using `penanceProject`](docs/USING_PENANCE_PROJECT.md): inputs, outputs, rebuilds
- [Examples](examples/README.md): complete flakes
- [Backpack](docs/BACKPACK.md)
- [Architecture](docs/ARCHITECTURE.md): how it works, and what is missing
- [Benchmarks and tests](docs/BENCHMARKS.md)
- [Contributing](CONTRIBUTING.md)

`nix run .#docs` serves the documentation as a book.

## License

Penance does not have a license yet; all rights are reserved until one is chosen. Do
not redistribute it before a LICENSE file lands.
