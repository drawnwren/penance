{
  self,
  forAllSystems,
  pkgsFor,
  stackageResolver,
  hackageStateVarVersion,
}:
forAllSystems (
  system:
  let
    pkgs = pkgsFor.${system};
    # Evaluating Penance needs `builtins.wasm`, which nixpkgs' Nix does not have, so
    # the suites run the caller's Nix.
    useBenchmarkNix = ''
      if [ -z "''${PENANCE_NIX_BIN:-}" ]; then
        PENANCE_NIX_BIN="$(command -v nix)"
        export PENANCE_NIX_BIN
        export NIX_CONFIG="extra-experimental-features = nix-command flakes ca-derivations dynamic-derivations recursive-nix wasm-builtin
      ''${NIX_CONFIG:-}"
      fi
    '';
    benchmarkSource = builtins.path {
      name = "penance-benchmark-source";
      path = ../..;
      filter =
        path: _type:
        let
          name = builtins.baseNameOf path;
        in
        name != ".git"
        && name != ".penance"
        && name != "dist-newstyle"
        && name != "target"
        && name != "result"
        && name != "bench-results"
        && !(pkgs.lib.hasPrefix "result-" name);
    };
    validationGhc = self.packages.${system}.penanceBenchShellGhc;
    stackageValidationGhc = pkgs.haskell.compiler.ghc9123 or validationGhc;
    programs = self.packages.${system}.plannerBin;
    # A program that runs commands of Nix.
    suite =
      name: runtimeInputs: text:
      pkgs.writeShellApplication {
        inherit name runtimeInputs;
        text = useBenchmarkNix + text;
      };
    script = name: "${../../scripts}/${name}.sh";
    packageTools = [
      pkgs.cabal-install
      pkgs.cabal2nix
      pkgs.coreutils
      pkgs.findutils
      pkgs.gnugrep
      pkgs.jq
      pkgs.perl
    ];
    phases =
      name: matrix:
      suite name [ ] ''
        export PENANCE_PHASE_BENCH_FLAKE=''${PENANCE_PHASE_BENCH_FLAKE:-path:${benchmarkSource}}
        exec ${programs}/bin/penance-architecture-bench --matrix ${matrix} "$@"
      '';
    # Every suite that `bench` runs after `bench-megacorp`.
    suites = {
      validate-hackage-package = suite "validate-hackage-package" packageTools ''
        export PENANCE_REPO=''${PENANCE_REPO:-${self}}
        export PENANCE_COMPILER=''${PENANCE_COMPILER:-ghc-${validationGhc.version}}
        export PENANCE_COMPILER_NIX_NAME=''${PENANCE_COMPILER_NIX_NAME:-ghc${
          pkgs.lib.replaceStrings [ "." ] [ "" ] validationGhc.version
        }}
        export PENANCE_GHC_PKG=''${PENANCE_GHC_PKG:-${validationGhc}/bin/ghc-pkg}
        export PENANCE_REPENT_BIN=''${PENANCE_REPENT_BIN:-${programs}/bin/repent}
        exec ${script "validate-hackage-package"} "$@"
      '';
      bench-stackage-package = suite "bench-stackage-package" (packageTools ++ [ pkgs.curl ]) ''
        export PENANCE_REPO=''${PENANCE_REPO:-${self}}
        export PENANCE_GHC_PKG=''${PENANCE_GHC_PKG:-${stackageValidationGhc}/bin/ghc-pkg}
        export PENANCE_REPENT_BIN=''${PENANCE_REPENT_BIN:-${programs}/bin/repent}
        exec ${script "bench-stackage-package"} "$@"
      '';
      bench-architecture-phases = phases "bench-architecture-phases" ../../tests/architecture/phase-matrix.json;
      bench-architecture-functionality = phases "bench-architecture-functionality" ../../tests/architecture/functionality-gap-matrix.json;
      bench-rebuild-scenarios = suite "bench-rebuild-scenarios" [ ] ''
        exec ${programs}/bin/penance-rebuild-bench \
          --scenarios ${../../tests/architecture/rebuild-scenarios.json} \
          "$@"
      '';
      bench-dynamic-probes =
        suite "bench-dynamic-probes"
          [
            pkgs.coreutils
            pkgs.diffutils
            pkgs.findutils
            pkgs.gnugrep
            pkgs.gnused
            pkgs.gnutar
            pkgs.jq
            pkgs.perl
          ]
          ''
            exec ${script "bench-dynamic-probes"} "$@"
          '';
      bench-workflows =
        suite "bench-workflows"
          [
            pkgs.coreutils
            pkgs.findutils
            pkgs.gawk
            pkgs.git
            pkgs.gnugrep
            pkgs.gnused
            pkgs.gnutar
            pkgs.perl
          ]
          ''
            export PENANCE_REPO=''${PENANCE_REPO:-${benchmarkSource}}
            exec ${script "bench-workflows"} "$@"
          '';
      bench-surface-parity = suite "bench-surface-parity" [ ] ''
        exec "$PENANCE_NIX_BIN" build path:${self}#checks.${system}.bench-surface-parity --no-link -L "$@"
      '';
    };
    bench-megacorp = suite "bench-megacorp" [ pkgs.python3 ] ''
      export PENANCE_BENCH_FLAKE=''${PENANCE_BENCH_FLAKE:-path:${benchmarkSource}}
      exec python3 ${benchmarkSource}/tests/bench/megacorp/bench.py "$@"
    '';
    # Everything. A new suite also needs a row in `planner-bin/app/bench/Main.hs`.
    bench = suite "bench" [ ] ''
      live_root_dir="$(mktemp -d "''${TMPDIR:-/tmp}/penance-bench-live.XXXXXX")"
      nix-store \
        --add-root "$live_root_dir/root" \
        --realise "$(dirname "$(dirname "$0")")" \
        >/dev/null
      trap 'rm -rf "$live_root_dir"' EXIT

      # Keep the suite defaults on the same pins the flake proofs use.
      export PENANCE_BENCH_STACKAGE_RESOLVER=''${PENANCE_BENCH_STACKAGE_RESOLVER:-${stackageResolver}}
      export PENANCE_BENCH_HACKAGE_PACKAGE=''${PENANCE_BENCH_HACKAGE_PACKAGE:-StateVar-${hackageStateVarVersion}}
      export PENANCE_DYNAMIC_PROBES_FLAKE=''${PENANCE_DYNAMIC_PROBES_FLAKE:-${benchmarkSource}}

      megacorp_status=0
      ${pkgs.lib.getExe bench-megacorp} || megacorp_status=$?

      ${programs}/bin/penance-bench \
        --system ${system} \
        --suites ${
          pkgs.symlinkJoin {
            name = "penance-bench-suites";
            paths = builtins.attrValues suites;
          }
        } \
        "$@"
      exit "$megacorp_status"
    '';
    docs = pkgs.writeShellApplication {
      name = "penance-docs";
      runtimeInputs = [
        pkgs.mdbook
        pkgs.mdbook-mermaid
      ];
      text = ''
        book_root=''${PENANCE_DOCS_ROOT:-$PWD}
        if [ ! -f "$book_root/book.toml" ]; then
          book_root=${self}
        fi

        book_work="$(mktemp -d "''${TMPDIR:-/tmp}/penance-docs.XXXXXX")"
        trap 'rm -rf "$book_work"' EXIT
        cp -R "$book_root"/. "$book_work"
        chmod -R u+w "$book_work"
        mdbook-mermaid install "$book_work"

        mdbook serve "$book_work" \
          --hostname "''${PENANCE_DOCS_HOST:-127.0.0.1}" \
          --port "''${PENANCE_DOCS_PORT:-3000}" \
          "$@"
      '';
    };
  in
  builtins.mapAttrs
    (_: program: {
      type = "app";
      program = pkgs.lib.getExe program;
    })
    (
      suites
      // {
        inherit bench bench-megacorp docs;
        inherit (self.packages.${system}) repent;
      }
    )
)
