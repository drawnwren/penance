{
  self,
  forAllSystems,
  pkgsFor,
}:
forAllSystems (
  system:
  let
    pkgs = pkgsFor.${system};
    stateVarOverrideSource = pkgs.fetchurl {
      name = "StateVar-1.2.2-package-set-override.tar.gz";
      url = "https://hackage.haskell.org/package/StateVar-1.2.2/StateVar-1.2.2.tar.gz";
      hash = "sha256-Xks52jlWVqWYJ7AoBQiq/ccDNXmLUOXW/VJZYCYlGCU=";
    };
    sharedPackageSet = self.lib.${system}.packageSet {
      source = ../../planner-bin/test/data/package-set.nix;
      hackageNix = ../penance-hackage;
      overrides = {
        StateVar = {
          src = stateVarOverrideSource;
          package =
            { previous, ... }:
            assert previous.src == stateVarOverrideSource;
            previous.overrideAttrs (old: {
              postInstall = (old.postInstall or "") + ''
                conf_dir="$(find "$out/lib" -type d -name package.conf.d | head -n 1)"
                test -n "$conf_dir"
                cat > "$conf_dir/penance-regression-internal.conf" <<'EOF'
                name: z-StateVar-z-penance-regression-internal
                lib-name: penance-regression-internal
                version: 1.2.2
                id: z-StateVar-z-penance-regression-internal-1.2.2
                key: z-StateVar-z-penance-regression-internal-1.2.2
                exposed: False
                exposed-modules:
                import-dirs:
                library-dirs:
                hs-libraries:
                depends:
                EOF
                touch "$out/penance-package-set-override"
              '';
            });
        };
      };
    };
    inherit (import ./lock.nix { inherit (pkgs) lib; })
      editHackageUnits
      editUnits
      readLock
      unitNamed
      ;
    sharedPackageSetRawLock = readLock ../../tests/fixtures/lock-external;
    sharedStateVarUnit = unitNamed "StateVar" sharedPackageSetRawLock;
    editStateVar = editUnits (unit: unit.unitId == sharedStateVarUnit.unitId);
    nullMainLibraryLock = editStateVar (_: { component = null; }) sharedPackageSetRawLock;
    nullMainLibraryProject = self.lib.${system}.penanceProject {
      src = ../../tests/fixtures;
      projectRoot = "lock-external";
      hackageNix = ../penance-hackage;
      lockOverride = nullMainLibraryLock;
    };
    nullMainLibraryExecutable =
      nullMainLibraryProject.packages.lock-external.components."exe:lock-external";
    nullMainLibrarySlice =
      nullMainLibraryProject.packages.lock-external.externalUnits.${sharedStateVarUnit.unitId};
    sharedStateVarInternalUnit = sharedStateVarUnit // {
      unitId = "StateVar-1.2.2-penance-regression-internal";
      component = "lib:penance-regression-internal";
    };
    sharedPackageSetLock = sharedPackageSetRawLock // {
      packageSetHash = sharedPackageSet.__penance.hash;
      externalUnits =
        (editStateVar (unit: {
          depends = unit.depends ++ [ sharedStateVarInternalUnit.unitId ];
        }) sharedPackageSetRawLock).externalUnits
        ++ [ sharedStateVarInternalUnit ];
    };
    sharedPackageSetProject = self.lib.${system}.penanceProject {
      src = ../../tests/fixtures;
      projectRoot = "lock-external";
      packageSet = sharedPackageSet;
      lockOverride = sharedPackageSetLock;
    };
    corruptedSharedPackageSetLock = editHackageUnits (unit: {
      sdist = unit.sdist // {
        sha256 = "sha256-AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=";
      };
    }) sharedPackageSetLock;
    corruptedSharedPackageSetEvaluation =
      builtins.tryEval
        (self.lib.${system}.penanceProject {
          src = ../../tests/fixtures;
          projectRoot = "lock-external";
          packageSet = sharedPackageSet;
          lockOverride = corruptedSharedPackageSetLock;
        }).packages.lock-external.components."exe:lock-external".drvPath;
    overriddenExternalPackage =
      sharedPackageSetProject.packages.lock-external.externalPackages.${sharedStateVarUnit.unitId};
    overriddenExternalSlice =
      sharedPackageSetProject.packages.lock-external.externalUnits.${sharedStateVarUnit.unitId};
    overriddenExternalInternalSlice =
      sharedPackageSetProject.packages.lock-external.externalUnits.${sharedStateVarInternalUnit.unitId};
  in
  {
    penance-tests =
      pkgs.runCommand "penance-tests-check"
        {
          nativeBuildInputs = [ pkgs.gnugrep ];
        }
        ''
          logs=${self.packages.${system}.plannerBin}/share/penance-tests
          test -f "$logs/penance-planner-0.1.0.0-penance-tests.log"
          grep -Eq 'All [0-9]+ tests passed' "$logs/penance-planner-0.1.0.0-penance-tests.log"
          touch "$out"
        '';
    first-lock-shell =
      let
        args = {
          src = ../../tests/fixtures/simple-lib;
          lockFile = "absent.lock";
          compiler = "ghc-9.12.3";
          index-state = "2026-04-01T00:00:00Z";
        };
        project = self.lib.${system}.penanceProject;
        unlocked = project (args // { includeRepent = true; });
        shell = unlocked.devShells.default;
        locked = project { inherit (args) src; };
        tooOld =
          builtins.tryEval
            (project (
              args
              // {
                compiler = "ghc-9.10.3";
                includeRepent = true;
              }
            )).devShells.default.drvPath;
      in
      assert !tooOld.success;
      assert (project args).devShells == { };
      assert unlocked.devShells.packages == { };
      assert !unlocked.capabilities.lockEvaluation;
      assert locked.devShells.packages ? simple-lib;
      assert locked.devShells.default ? PENANCE_LOCK_SCHEMA;
      pkgs.runCommand "penance-first-lock-shell"
        {
          inherit (shell)
            nativeBuildInputs
            PENANCE_COMPILER
            PENANCE_GHC_PKG
            PENANCE_INDEX_STATE
            ;
          inherit (pkgs) jq;
        }
        ''
          export HOME="$TMPDIR"
          mkdir project
          cd project
          cp -R ${args.src}/{cabal.project,simple-lib.cabal,src} .
          test ! -e penance.lock
          test "ghc-$(ghc --numeric-version)" = "$PENANCE_COMPILER"
          repent
          "$jq/bin/jq" -e --arg ghc "$PENANCE_COMPILER" --arg state "$PENANCE_INDEX_STATE" '
            .compiler == $ghc and .indexState == $state and
            [.packages[].name] == ["simple-lib"]
          ' penance.lock
          cp penance.lock "$out"
        '';
    stale-lock = import ./stale-lock.nix {
      inherit (pkgs) lib;
      inherit pkgs;
      penanceLib = self.lib.${system};
    };
    repent-lock-proof = self.packages.${system}.repentBench;
    c-sources = self.packages.${system}.penanceCSources;
    dependency-inputs = self.packages.${system}.penanceDependencyInputs;
    same-as-cabal = import ./same-as-cabal.nix {
      mode = "component";
      inherit pkgs;
      inherit (pkgs) lib;
      penanceLib = self.lib.${system};
    };
    interface-closure = import ./interface-closure.nix {
      inherit pkgs;
      inherit (pkgs) lib;
      penanceLib = self.lib.${system};
    };
    # Only the component that uses the field is refused.
    unsupported-field =
      let
        inherit
          ((self.lib.${system}.penanceProject { src = ../../tests/fixtures/unsupported-field; })
            .packages.unsupported-field
          )
          components
          ;
      in
      assert !(builtins.tryEval components."test:unsupported-field-test".drvPath).success;
      components."exe:unsupported-field";
    external-null-main-library =
      pkgs.runCommand "penance-external-null-main-library-proof"
        {
          nativeBuildInputs = [
            pkgs.gnugrep
            pkgs.jq
          ];
        }
        ''
          ${nullMainLibraryExecutable}/bin/lock-external > "$TMPDIR/output"
          grep -qx lock-external "$TMPDIR/output"
          test "$(find ${nullMainLibrarySlice}/lib/package.conf.d -name '*.conf' -type f | wc -l | tr -d ' ')" = 1
          grep -R '^name:[[:space:]]*StateVar$' ${nullMainLibrarySlice}/lib/package.conf.d
          jq -e --arg unitId ${pkgs.lib.escapeShellArg sharedStateVarUnit.unitId} \
            '.directHackageUnitIds == [$unitId]' \
            ${nullMainLibraryExecutable.compile}/metadata.json
          touch "$out"
        '';
    allow-newer = import ./allow-newer.nix {
      inherit (pkgs) lib;
      inherit pkgs;
      penanceLib = self.lib.${system};
      inherit (self.packages.${system}) repent;
    };
    patched-dependency = import ./patched-dependency.nix {
      inherit (pkgs) lib;
      inherit pkgs;
      penanceLib = self.lib.${system};
    };
    incremental = import ./incremental.nix {
      inherit pkgs;
      penanceLib = self.lib.${system};
    };
    "incremental-9_14" = import ./incremental.nix {
      inherit pkgs;
      penanceLib = self.lib.${system};
      lockFile = "penance-9.14.lock";
    };
    backpack-instances = self.packages.${system}.penanceBackpackInstances;
    backpack-layers = self.packages.${system}.penanceBackpackLayers;
    features-9_14 = self.packages.${system}.penanceGhc914;
    custom-setup = self.packages.${system}.penanceCustomSetup;
    generated-modules = self.packages.${system}.penanceGeneratedModules;
    foreign-library = import ./foreign-library.nix {
      inherit pkgs;
      penanceLib = self.lib.${system};
    };
    hie = import ./hie.nix {
      inherit (pkgs) lib;
      inherit pkgs;
      penanceLib = self.lib.${system};
      inherit (self.packages.${system}) repent;
    };
    backpack-projection = self.packages.${system}.penanceBackpackProjection;
    backpack-mixins = self.packages.${system}.penanceBackpackMixins;
    backpack-rebuild-matrix = self.packages.${system}.penanceBackpackRebuildMatrix;
    splice-depends = import ./splice-depends.nix {
      inherit (pkgs) lib;
      inherit pkgs;
      penanceLib = self.lib.${system};
    };
    "splice-depends-9_14" = import ./splice-depends.nix {
      inherit (pkgs) lib;
      inherit pkgs;
      penanceLib = self.lib.${system};
      lockFile = "penance-9.14.lock";
    };
    native-name-collision =
      let
        src = ../../tests/fixtures/native-name-collision;
        haskellPackages = pkgs.haskell.packages.ghc9123;
        project = self.lib.${system}.penanceProject {
          inherit src;
          hackageNix = src + "/nix/penance-hackage";
          nativeBuildInputs = [ pkgs.pkg-config ];
        };
      in
      # Both native libraries must really be shadowed for this to prove anything.
      assert haskellPackages ? libpq && haskellPackages ? zlib;
      pkgs.runCommand "penance-native-name-collision-proof" { } ''
        test "$(${
          project.packages.native-name-collision.components."exe:native-name-collision"
        }/bin/native-name-collision)" = "round trip"
        touch "$out"
      '';
    shared-package-set =
      assert !corruptedSharedPackageSetEvaluation.success;
      assert
        sharedPackageSetProject.devShells.default.PENANCE_PACKAGE_SET
        == toString sharedPackageSet.__penance.source;
      pkgs.runCommand "penance-shared-package-set-proof" { } ''
        test -x ${
          sharedPackageSetProject.packages.lock-external.components."exe:lock-external"
        }/bin/lock-external
        test -f ${overriddenExternalPackage}/penance-package-set-override
        test "$(find ${overriddenExternalPackage}/lib -path '*/package.conf.d/*.conf' -type f | wc -l | tr -d ' ')" = 2
        test "$(find ${overriddenExternalSlice}/lib/package.conf.d -name '*.conf' -type f | wc -l | tr -d ' ')" = 1
        grep -R '^name:[[:space:]]*StateVar$' ${overriddenExternalSlice}/lib/package.conf.d
        test "$(find ${overriddenExternalInternalSlice}/lib/package.conf.d -name '*.conf' -type f | wc -l | tr -d ' ')" = 1
        grep -R '^lib-name:[[:space:]]*penance-regression-internal$' ${overriddenExternalInternalSlice}/lib/package.conf.d
        test ${pkgs.lib.escapeShellArg sharedPackageSetProject.packageSetHash} = ${pkgs.lib.escapeShellArg sharedPackageSet.__penance.hash}
        touch "$out"
      '';
    hackage-lock-resolution =
      pkgs.runCommand "penance-hackage-lock-resolution"
        {
          nativeBuildInputs = [ pkgs.jq ];
        }
        ''
          root=${../..}
          while IFS= read -r -d $'\0' lock; do
            lock_dir="$(dirname "$lock")"
            while IFS= read -r expression; do
              test -n "$expression"
              if test -f "$lock_dir/nix/penance-hackage/$expression"; then
                continue
              fi
              if test -f "$root/nix/penance-hackage/$expression"; then
                continue
              fi
              echo "$lock: missing generated Hackage expression $expression" >&2
              exit 1
            done < <(jq -r '.externalUnits[] | select(.source == "hackage") | .nixExpression' "$lock")
          done < <(find "$root" -type f -name penance.lock -print0)

          test -x ${self.packages.${system}.penanceBenchViaLock}/bin/penance-bench
          test -x ${self.packages.${system}.penanceLockExternalViaLock}/bin/lock-external
          test -f ${self.packages.${system}.penanceMultiInstanceExternal}/enabled-metadata.json
          test -f ${self.packages.${system}.penanceMultiInstanceExternal}/disabled-metadata.json
          touch "$out"
        '';
    planner-wasm-provenance =
      pkgs.runCommand "penance-planner-wasm-provenance"
        {
          nativeBuildInputs = [
            pkgs.coreutils
            pkgs.diffutils
          ];
        }
        ''
          built=${self.packages.${system}.ghcWasmPlanner}/planner.wasm
          cmp ${../planner.wasm} "$built"

          cp "$built" corrupt.wasm
          chmod u+w corrupt.wasm
          printf '\\000' | dd of=corrupt.wasm bs=1 seek=1 count=1 conv=notrunc status=none
          if cmp -s ${../planner.wasm} corrupt.wasm; then
            echo "corrupted planner.wasm unexpectedly matched the committed artifact" >&2
            exit 1
          fi

          touch "$out"
        '';
    lowerer-wasm-provenance = self.packages.${system}.penanceLowererWasmProvenance;
    component-qualified-dependencies = self.packages.${system}.penanceComponentQualifiedDependencies;
    unit-cache-isolation = self.packages.${system}.penanceUnitCacheIsolation;
    multi-instance-external = self.packages.${system}.penanceMultiInstanceExternal;
    local-th-dependency = self.packages.${system}.penanceLocalThDependency;
    parallel-determinism-proof = self.packages.${system}.penanceParallelDeterminismProof;
    iface-canonicalizer-proof = self.packages.${system}.penanceIfaceCanonicalizerProof;
    bench-surface-parity =
      pkgs.runCommand "penance-bench-surface-parity"
        {
          nativeBuildInputs = [
            pkgs.diffutils
            pkgs.jq
            pkgs.perl
          ];
        }
        ''
          mkdir -p "$out"
          bash ${../../scripts/validate-surface-parity.sh} \
            ${self.packages.${system}.penanceBenchSurface} \
            ${self.packages.${system}.haskellNixBenchSurface} \
            ${../../tests/bench/vs-haskell-nix/project/penance-bench.cabal} \
            "$out"
        '';
    # Each benchmark program can read its matrix, and all targets in it exist.
    benchmark-matrices =
      let
        inherit (pkgs) lib;
        read = name: lib.importJSON (../../tests/architecture + "/${name}.json");
        inherit (read "phase-matrix") phases;
        rows = phases ++ (read "functionality-gap-matrix").phases;
        inherit (read "rebuild-scenarios") scenarios;
        targets =
          lib.catAttrs "penanceAttr" rows
          ++ lib.catAttrs "haskellNixAttr" rows
          ++ lib.concatMap (
            scenario: [ scenario.attr ] ++ lib.optional (scenario.mode == "module") "${scenario.attr}Planner"
          ) scenarios;
        missing = builtins.filter (target: !(self.packages.${system} ? ${target})) targets;
        ids = map (row: row.id) (rows ++ scenarios);
      in
      assert lib.assertMsg (missing == [ ]) "no packages for the benchmark targets: ${toString missing}";
      assert lib.assertMsg (lib.allUnique ids) "two benchmark rows have the same id";
      assert lib.assertMsg (lib.all (
        phase: phase.status == "comparison"
      ) phases) "phase-matrix.json is for comparisons only";
      pkgs.runCommand "penance-benchmark-matrices" { } ''
        programs=${self.packages.${system}.plannerBin}/bin
        for matrix in phase-matrix functionality-gap-matrix; do
          "$programs/penance-architecture-bench" --list \
            --matrix ${../../tests/architecture}/"$matrix.json" > /dev/null
        done
        "$programs/penance-rebuild-bench" --list \
          --scenarios ${../../tests/architecture/rebuild-scenarios.json} > /dev/null

        # A proof that nothing builds proves nothing.
        for package in ${
          toString (lib.subtractLists targets (builtins.attrNames self.packages.${system}))
        }; do
          if ! grep -rqw "$package" ${./checks.nix} ${./apps.nix} ${../../scripts} ${../../flake.nix}; then
            echo "no check, benchmark or script builds the package $package" >&2
            exit 1
          fi
        done

        touch "$out"
      '';
    # The workflow suite itself needs real builds; this keeps its script and its
    # generated project honest on every CI run.
    workflow-bench-static =
      pkgs.runCommand "penance-workflow-bench-static"
        {
          nativeBuildInputs = [
            pkgs.diffutils
            pkgs.jq
            pkgs.shellcheck
            self.packages.${system}.penanceBenchShellGhc
          ];
        }
        ''
          shellcheck -x ${../../scripts}/*.sh
          bash ${../../scripts/bench-workflows.sh} --list >/dev/null

          runghc ${../../tests/bench/workflows/Generate.hs} generated
          for file in $(cd generated && find . -type f); do
            cmp "generated/$file" "${../../tests/bench/workflows/project}/$file"
          done
          test "$(find generated -name '*.hs' | wc -l)" = \
            "$(find ${../../tests/bench/workflows/project} -name '*.hs' | wc -l)"
          jq -e '[.externalUnits[] | select(.source == "hackage")] | length >= 50' \
            ${../../tests/bench/workflows/project/penance.lock} >/dev/null
          touch "$out"
        '';
    nix-format =
      pkgs.runCommand "penance-nix-format-check"
        {
          nativeBuildInputs = [
            pkgs.findutils
            pkgs.nix
            pkgs.nixfmt
            pkgs.statix
          ];
        }
        ''
          mkdir nix-conf
          touch nix-conf/nix.conf
          export NIX_CONF_DIR="$PWD/nix-conf"
          # The sandbox of a multi-user Nix does not let the build create /nix/var.
          export NIX_STATE_DIR="$PWD/nix-state" NIX_LOG_DIR="$PWD/nix-log"

          find ${../..} -type f -name '*.nix' -print0 | sort -z > nix-files
          xargs -0 -n1 nix-instantiate --parse < nix-files >/dev/null
          xargs -0 nixfmt --check < nix-files
          statix check ${../..}
          touch "$out"
        '';
  }
)
