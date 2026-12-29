# Contributing

```sh
nix develop
nix build .#plannerBin
nix build .#checks.x86_64-linux.nix-format   # or your system
```

- A new mechanism needs a check that it works and one that it fails when it should.
  Do not relax a bound to make a failing row pass.
- Run `nix run .#bench` after changing lowering, a builder or a benchmark matrix.
- Run `repent --check` after changing a Cabal fixture.
- Update `docs/` and `CHANGELOG.md` in the same change.

Open work is listed in
[Deficiencies and Remediation](docs/ARCHITECTURE.md#deficiencies-and-remediation).

## Committed Wasm file

`nix/planner.wasm` is committed because building it during evaluation would be
import from derivation. After changing `planner-bin/src`, rebuild it on Linux:

```sh
nix build .#ghcWasmPlanner -o result-planner
install -m 0555 result-planner/planner.wasm nix/planner.wasm
```

`checks.<system>.planner-wasm-provenance` rebuilds it and compares every byte.
