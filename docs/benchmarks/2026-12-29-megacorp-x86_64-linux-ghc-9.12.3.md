# megacorp benchmark

- system: x86_64-linux, 16 CPUs
- date: 2026-12-29
- nix: nix (Determinate Nix 3.24.3) 2.35.6
- penance: c91f5f3 plus uncommitted changes, with foreign libraries
- megacorp: 8faca17, with its GHC changed from 9.10.3 to 9.12.3
- binary caches: none while timing
- repeats: 5; cells are the median time of `nix build`, evaluation included. The default
  repeats differed by at most 0.3 s; every run is in the `.tsv` beside this file

| Scenario | penance | haskell.nix |
|---|---:|---:|
| cold-local | 4.42s | 12.50s |
| no-op | 1.23s | 2.20s |
| foreign-library | 2.19s | 4.49s |
| splice | 2.56s | 4.77s |
| body-leaf | 3.85s | 11.77s |
| export-leaf | 3.79s | 11.79s |
| body-hub | 4.02s | 11.91s |
| type-error | 2.47s | 5.78s |

haskell.nix does more work here: it compiles the tests with `-O1`, Cabal's default, and
builds a shared version of the `vector-fftw` library. Penance uses `-O0` for tests and
builds shared libraries only where something loads them. With `--equal-work`, both sides
do both:

| Scenario | penance | haskell.nix |
|---|---:|---:|
| cold-local | 6.96s | 12.81s |
| body-leaf | 6.18s | 11.90s |
| body-hub | 6.37s | 11.92s |

Neither side builds documentation or profiling libraries. `vulkan-examples` is not
timed, because haskell.nix cannot evaluate it, also in megacorp as published: "does not
contain the package: VulkanMemoryAllocator". Penance builds all of it.
