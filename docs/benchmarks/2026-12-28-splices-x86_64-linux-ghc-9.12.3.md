# Workflow benchmark

- system: x86_64-linux, 16 CPUs
- date: 20261228T221054Z
- nix: nix (Determinate Nix 3.24.3) 2.35.6
- penance: 4bbe38e plus uncommitted changes, with splice detection
- binary caches: five, asked in turn for each content-addressed derivation
- repeats: 3; cells are median total (evaluation + build), then units built
- units are derivations for the Nix backends and modules for cabal

| Scenario | penance | haskell-nix | cabal |
|---|---:|---:|---:|
| cold-local | 22.77s (0.98 + 21.80), 5 | 44.05s (1.35 + 42.65), 5 | 40.57s, 121 |
| no-op | 1.12s (0.94 + 0.18), 0 | 1.35s (1.31 + 0.04), 0 | 0.09s, 0 |
| body-leaf | 8.50s (0.98 + 7.52), 2 | 14.57s (1.36 + 13.20), 2 | 2.93s, 1 |
| body-hub | 11.01s (0.95 + 10.06), 2 | 43.72s (1.35 + 42.37), 5 | 4.99s, 1 |
| export-leaf | 8.53s (0.96 + 7.58), 2 | 14.73s (1.36 + 13.37), 2 | 3.00s, 2 |
| export-hub | 22.41s (0.98 + 21.43), 5 | 43.80s (1.37 + 42.43), 5 | 7.02s, 9 |
| type-error | 5.67s (0.94 + 4.70), 1 | 8.59s (1.37 + 7.23), 1 | 0.95s, 1 |
| add-dependency | 10.63s (2.76 + 7.79), 2 | 18.32s (4.83 + 13.40), 3 | 5.00s, 1 |
| flip-flag | 10.84s (2.73 + 8.00), 2 | 19.81s (4.86 + 13.33), 3 | 5.14s, 2 |
| shell | 1.25s, 0 | 5.17s, 0 | - |
