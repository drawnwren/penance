{
  assertCrossHelloElf,
  backpackSrc,
  benchGhcPackageFlags,
  benchHpkgs,
  benchSrc,
  cSourcesSrc,
  crossHaskellCompilerAttr,
  crossHaskellCompilerName,
  crossHaskellGhcFor,
  crossHaskellTarget,
  crossHelloSrc,
  hackageStateVarVersion,
  haskellNixCrossAarch64,
  hpkgs,
  lockExternalSrc,
  localThDependencySrc,
  loweredProject,
  multiInstanceExternalSrc,
  penanceLib,
  pkgs,
  plannerBin,
  repentTool,
  simpleLibSrc,
  stackageResolver,
  stackageStateVarSnapshot,
  stackageStateVarSnapshotHash,
  stackageStateVarVersion,
  stripBin,
  writeMetadataJson,
  ...
}:
let
  inherit (penanceLib) penanceProject;
  penanceBenchShellGhc = penanceBenchDevShell.passthru.penanceGhc;
  # Real program builds in both modes, for the haskell.nix comparison.
  penanceBenchComponent = penanceBenchViaLock;
  penanceBenchModule =
    (penanceProject {
      src = benchSrc;
      compiler = "ghc-9.12.3";
      index-state = "2026-02-01T00:00:00Z";
      mode = "module";
    }).packages."penance-bench".components."exe:penance-bench";
  penanceBenchLockProject = penanceProject {
    src = benchSrc;
    compiler = "ghc-9.12.3";
    index-state = "2026-02-01T00:00:00Z";
    mode = "component";
  };
  penanceBenchSurface = penanceBenchLockProject.surface;
  penanceBenchLibViaLock = penanceBenchLockProject.packages."penance-bench".components.lib;
  penanceBenchViaLock =
    penanceBenchLockProject.packages."penance-bench".components."exe:penance-bench";
  penanceBenchTestViaLock =
    penanceBenchLockProject.packages."penance-bench".components."test:penance-bench-test";
  penanceBenchBenchmarkViaLock =
    penanceBenchLockProject.packages."penance-bench".components."bench:penance-bench-benchmark";
  penanceBenchDevShell = penanceBenchLockProject.devShells.default;
  penanceBenchO1LockProject = penanceProject {
    src = benchSrc;
    compiler = "ghc-9.12.3";
    index-state = "2026-02-01T00:00:00Z";
    mode = "component";
    ghcOptions = [ "-O1" ];
  };
  penanceBenchO1ViaLock =
    penanceBenchO1LockProject.packages."penance-bench".components."exe:penance-bench";
  penanceSimpleLibLockProject = penanceProject {
    src = simpleLibSrc;
    compiler = "ghc-9.12.3";
    index-state = "2026-04-01T00:00:00Z";
    mode = "component";
  };
  penanceSimpleLibViaLock = penanceSimpleLibLockProject.packages."simple-lib".components.lib;
  cSourcesProject = penanceProject {
    src = cSourcesSrc;
    compiler = "ghc-9.12.3";
    index-state = "2026-04-01T00:00:00Z";
    mode = "component";
  };
  cSourcesExecutable = cSourcesProject.packages."c-sources".components."exe:c-sources";
  dependencyBuildInput = pkgs.writeTextDir "include/penance_build_input.h" ''
    #define PENANCE_BUILD_INPUT_BIAS 1
  '';
  dependencyNativeBuildInput = pkgs.writeShellScriptBin "penance-native-build-probe" ''
    exit 0
  '';
  dependencyRuntimeInput = pkgs.writeShellScriptBin "penance-runtime-probe" ''
    printf 'runtime-probe\n'
  '';
  # Overrides of build options apply to the lowered project; the lock only holds
  # what the solver decided.
  cSourcesLowered = loweredProject cSourcesSrc;
  cSourcesDependencyLock = cSourcesLowered // {
    packages = map (
      package:
      package
      // {
        components = map (
          component:
          if component.name == "lib" then
            component
            // {
              ccOptions = (component.ccOptions or [ ]) ++ [ "-DPENANCE_BUILD_INPUT_PROBE" ];
            }
          else
            component
        ) package.components;
      }
    ) cSourcesLowered.packages;
  };
  dependencyInputsProject = penanceProject {
    src = cSourcesSrc;
    compiler = "ghc-9.12.3";
    index-state = "2026-04-01T00:00:00Z";
    mode = "component";
    lockOverride = cSourcesDependencyLock;
    buildInputs = [ dependencyBuildInput ];
    nativeBuildInputs = [ dependencyNativeBuildInput ];
    runtimeInputs = [ dependencyRuntimeInput ];
    runtimeEnvironment.PENANCE_RUNTIME_SENTINEL = "runtime-default";
  };
  dependencyInputsExecutable =
    dependencyInputsProject.packages."c-sources".components."exe:c-sources";
  penanceCSources =
    pkgs.runCommand "penance-c-sources-proof"
      {
        nativeBuildInputs = [ pkgs.gnugrep ];
      }
      ''
        mkdir -p "$out"
        ${cSourcesExecutable}/bin/c-sources > "$out/output.txt"
        grep -qx 42 "$out/output.txt"
      '';
  penanceDependencyInputs =
    assert builtins.elem dependencyBuildInput dependencyInputsExecutable.compile.buildInputs;
    assert builtins.elem dependencyNativeBuildInput
      dependencyInputsExecutable.compile.nativeBuildInputs;
    assert dependencyInputsProject.devShells.default.PENANCE_RUNTIME_SENTINEL == "runtime-default";
    pkgs.runCommand "penance-dependency-inputs-proof"
      {
        nativeBuildInputs = [
          pkgs.gnugrep
        ];
      }
      ''
        mkdir -p "$out"
        ${dependencyInputsExecutable}/bin/c-sources > "$out/build-input.txt"
        grep -qx 42 "$out/build-input.txt"

        env -i ${dependencyInputsExecutable}/bin/c-sources runtime > "$out/runtime-default.txt"
        sed -n '1p' "$out/runtime-default.txt" | grep -qx runtime-default
        sed -n '2p' "$out/runtime-default.txt" | grep -F ${dependencyRuntimeInput}/bin

        env -i PENANCE_RUNTIME_SENTINEL=caller-value \
          ${dependencyInputsExecutable}/bin/c-sources runtime > "$out/runtime-override.txt"
        sed -n '1p' "$out/runtime-override.txt" | grep -qx caller-value
      '';
  penanceLockExternalProject = penanceProject {
    src = lockExternalSrc;
    hackageNix = ../../../penance-hackage;
    compiler = "ghc-9.12.3";
    index-state = "2026-02-01T00:00:00Z";
    mode = "component";
  };
  penanceLockExternalViaLock =
    penanceLockExternalProject.packages."lock-external".components."exe:lock-external";
  localThDependencyProject = penanceProject {
    src = localThDependencySrc;
    compiler = "ghc-9.12.3";
    index-state = "2026-04-01T00:00:00Z";
    mode = "component";
  };
  localThConsumer =
    localThDependencyProject.packages."local-th-consumer".components."exe:local-th-consumer";
  localThLowered = loweredProject localThDependencySrc;
  localThInterfaceLock = localThLowered // {
    packages = map (
      package:
      if package.name == "local-th-consumer" then
        package
        // {
          components = map (
            component:
            if component.name == "exe:local-th-consumer" then
              component // { needsFullDb = false; }
            else
              component
          ) package.components;
        }
      else
        package
    ) localThLowered.packages;
  };
  localThInterfaceProject = penanceProject {
    src = localThDependencySrc;
    compiler = "ghc-9.12.3";
    index-state = "2026-04-01T00:00:00Z";
    mode = "component";
    lockOverride = localThInterfaceLock;
  };
  localThInterfaceConsumer =
    localThInterfaceProject.packages."local-th-consumer".components."exe:local-th-consumer";
  penanceLocalThDependency =
    assert localThConsumer.compile.localDependencyDb == "dbFull";
    assert localThInterfaceConsumer.compile.localDependencyDb == "dbIface";
    assert localThConsumer.compile.drvPath != localThInterfaceConsumer.compile.drvPath;
    pkgs.runCommand "penance-local-th-dependency-proof"
      {
        nativeBuildInputs = [ pkgs.jq ];
      }
      ''
        mkdir -p "$out"
        ${localThConsumer}/bin/local-th-consumer > "$out/output.txt"
        grep -qx local-th-producer "$out/output.txt"
        jq -e '.localDependencyDb == "dbFull"' ${localThConsumer.compile}/metadata.json >/dev/null
        cp ${localThConsumer.compile}/metadata.json "$out/compile-metadata.json"
      '';
  multiInstanceExternalProject = penanceProject {
    src = multiInstanceExternalSrc;
    hackageNix = multiInstanceExternalSrc + "/nix/penance-hackage";
    mode = "component";
  };
  multiInstanceEnabled =
    multiInstanceExternalProject.packages."multi-instance-external".components."exe:consumer-enabled";
  multiInstanceDisabled =
    multiInstanceExternalProject.packages."multi-instance-external".components."exe:consumer-disabled";
  multiInstanceRawLock = builtins.fromJSON (
    builtins.readFile (multiInstanceExternalSrc + "/penance.lock")
  );
  multiInstanceCorruptLock = multiInstanceRawLock // {
    packages = map (
      package:
      package
      // {
        components = map (
          component:
          if component.name == "exe:consumer-enabled" then
            component // { externalDepends = [ "missing-hashable-unit" ]; }
          else
            component
        ) package.components;
      }
    ) multiInstanceRawLock.packages;
  };
  multiInstanceCorruptResult = builtins.tryEval (
    builtins.deepSeq (penanceLib.lowerProject {
      src = multiInstanceExternalSrc;
      lockText = builtins.toJSON multiInstanceCorruptLock;
    }) true
  );
  penanceMultiInstanceExternal =
    assert !multiInstanceCorruptResult.success;
    pkgs.runCommand "penance-multi-instance-external-proof"
      {
        nativeBuildInputs = [ pkgs.jq ];
      }
      ''
        mkdir -p "$out"

        ${multiInstanceEnabled}/bin/consumer-enabled > "$out/enabled.txt"
        ${multiInstanceDisabled}/bin/consumer-disabled > "$out/disabled.txt"

        jq -e '
          .directHackageUnitIds == ["hashable-1.5.0.0-random-enabled"]
        ' ${multiInstanceEnabled.compile}/metadata.json >/dev/null
        jq -e '
          .directHackageUnitIds == ["hashable-1.5.0.0-random-disabled"]
        ' ${multiInstanceDisabled.compile}/metadata.json >/dev/null

        cp ${multiInstanceEnabled.compile}/metadata.json "$out/enabled-metadata.json"
        cp ${multiInstanceDisabled.compile}/metadata.json "$out/disabled-metadata.json"
        printf '%s\n' rejected > "$out/corrupted-edge.txt"
      '';
  mkPenanceModuleGranularBench =
    name:
    let
      core =
        pkgs.runCommand "${name}-core"
          {
            nativeBuildInputs = [
              benchHpkgs.ghc
              pkgs.findutils
              pkgs.gnugrep
              plannerBin
            ];
          }
          ''
            mkdir -p "$out/bin" build
            cp -R ${benchSrc} source
            chmod -R u+w source
            cd source

            dep_flags=(
              -dep-suffix ""
              -include-pkg-deps
              -isrc
              -iapp
              -odir ../build
              -hidir ../build
              ${benchGhcPackageFlags}
            )
            ghc -M "''${dep_flags[@]}" -dep-makefile "$out/module-deps.mk" app/Main.hs src/Bench/*.hs

            penance-plan module-order \
              --makefile "$out/module-deps.mk" \
              --out "$out/module-order.txt"
            penance-plan module-plan \
              --makefile "$out/module-deps.mk" \
              --lock ${pkgs.writeText "penance-bench-lowered.json" (builtins.toJSON (loweredProject benchSrc))} \
              --component exe:penance-bench \
              --out "$out/module-plan.json"

            common_flags=(
              -isrc
              -iapp
              -i../build
              -odir ../build
              -hidir ../build
              ${benchGhcPackageFlags}
            )
            : > "$out/compile-log.txt"
            while IFS= read -r module; do
              echo "$module" >> "$out/compile-log.txt"
              extra_flags=()
              if [ "$module" = "src/Bench/TH.hs" ]; then
                extra_flags=(-dynamic-too)
              fi
              ghc "''${common_flags[@]}" "''${extra_flags[@]}" -c "$module"
            done < "$out/module-order.txt"
            ghc \
              -o "$out/bin/penance-bench" \
              $(find ../build -name '*.o' | sort) \
              ${benchGhcPackageFlags}
            ${stripBin} -x "$out/bin/penance-bench"

            "$out/bin/penance-bench" > "$out/output.txt"
            grep -q "generated:penance-bench" "$out/output.txt"
          '';
    in
    pkgs.runCommand name { } ''
      mkdir -p "$out/bin"
      ln -s ${core}/bin/penance-bench "$out/bin/penance-bench"
      cp ${core}/module-deps.mk "$out/module-deps.mk"
      cp ${core}/module-order.txt "$out/module-order.txt"
      cp ${core}/module-plan.json "$out/module-plan.json"
      cp ${core}/compile-log.txt "$out/compile-log.txt"
      cp ${core}/output.txt "$out/output.txt"
      "$out/bin/penance-bench" > "$out/output.txt.check"
      cmp ${core}/output.txt "$out/output.txt.check"
    '';
  # Shared verification tail for both sides of the
  # HN-tests-benches-checks comparison row: the row only measures
  # equivalent work if both sides run the same checks and emit the
  # same checks.json shape.
  runBenchChecks = testRef: benchmarkRef: ''
    "${testRef}" > "$out/test.out"
    "${benchmarkRef}" > "$out/benchmark.out"
    grep -q "rendered-bytes=" "$out/benchmark.out"

    cat > "$out/checks.json" <<JSON
    {"schema":"penance/tests-benches-checks/1","test":"${testRef}","benchmark":"${benchmarkRef}"}
    JSON
  '';
  penanceBenchChecks = pkgs.runCommand "penance-bench-checks" { } ''
    mkdir -p "$out"
    ${runBenchChecks "${penanceBenchTestViaLock}/bin/penance-bench-test" "${penanceBenchBenchmarkViaLock}/bin/penance-bench-benchmark"}
  '';
  # The locked StateVar unit, as every consumer of the lock gets it.
  stateVarUnitId =
    (pkgs.lib.findFirst (unit: unit.name == "StateVar") (throw "lock-external must lock StateVar")
      (builtins.fromJSON (builtins.readFile (lockExternalSrc + "/penance.lock"))).externalUnits
    ).unitId;
  penanceStateVarUnit =
    penanceLockExternalProject.packages."lock-external".externalPackages.${stateVarUnitId};
  mkLibraryManifest =
    name: root: metadata:
    pkgs.runCommand name
      {
        nativeBuildInputs = [
          pkgs.findutils
        ];
      }
      ''
        mkdir -p "$out"
        test -e ${root}
        find ${root} -type f | sort > "$out/files.txt"
        test -s "$out/files.txt"
        ${writeMetadataJson metadata}
      '';
  # Builds the benchmark project with `cabal build all` inside a development
  # shell. Both sides of the shell row run this.
  mkShellProof =
    name: shell:
    shell.overrideAttrs (old: {
      inherit name;
      nativeBuildInputs = (old.nativeBuildInputs or [ ]) ++ [
        pkgs.cabal-install
        pkgs.gnugrep
      ];
      phases = [ "buildPhase" ];
      buildPhase = ''
        mkdir -p "$out/bin" build
        cp -R ${benchSrc} source
        chmod -R u+w source
        cd source
        export HOME="$TMPDIR/home"
        export CABAL_DIR="$TMPDIR/cabal"
        mkdir -p "$HOME" "$CABAL_DIR"
        # No repositories: everything must come from the shell.
        : > "$CABAL_DIR/config"
        ${pkgs.cabal-install}/bin/cabal build all -v1 2>&1 | tee "$out/cabal-build.log"
        external_builds="$(grep -E 'Downloading|Building [a-z].*-[0-9]' "$out/cabal-build.log" | grep -vc 'penance-bench-0\.1\.0\.0' || true)"
        test "$external_builds" = 0
        exe="$(find dist-newstyle -type f -perm -0100 -name penance-bench | head -n 1)"
        test -n "$exe"
        cp "$exe" "$out/bin/penance-bench"
        "$out/bin/penance-bench" > "$out/output.txt"
        grep -q "generated:penance-bench" "$out/output.txt"
      '';
    });
  mkVariantBundle =
    name: entries:
    pkgs.runCommand name { } (
      ''
        mkdir -p "$out/variants"
      ''
      + pkgs.lib.concatStringsSep "\n" (
        map (entry: ''
          ln -s ${entry.path} "$out/variants/${entry.name}"
          test -e "$out/variants/${entry.name}"
        '') entries
      )
      + ''
        cat > "$out/variants.json" <<'JSON'
        ${builtins.toJSON {
          schema = "penance/project-variants/1";
          variants = map (entry: entry.name) entries;
        }}
        JSON
      ''
    );
  penanceHackageStateVar =
    mkLibraryManifest "penance-hackage-StateVar-${hackageStateVarVersion}" penanceStateVarUnit
      {
        schema = "penance/hackage-package-set/1";
        package = "StateVar";
        version = hackageStateVarVersion;
        source = "penance.lock";
      };
  # The pinned snapshot must resolve to the version the lock holds.
  penanceStackageStateVar =
    assert builtins.hashFile "sha256" stackageStateVarSnapshot == stackageStateVarSnapshotHash;
    assert penanceStateVarUnit.version == stackageStateVarVersion;
    mkLibraryManifest "penance-stackage-${stackageResolver}-StateVar" penanceStateVarUnit {
      schema = "penance/stackage-snapshot/1";
      resolver = stackageResolver;
      package = "StateVar";
      version = stackageStateVarVersion;
      source = "penance.lock";
    };
  penanceBenchShell = mkShellProof "penance-bench-shell" penanceBenchDevShell;
  backpackProject = penanceProject {
    src = backpackSrc;
    compiler = "ghc-9.12.3";
    index-state = "2026-04-01T00:00:00Z";
    mode = "component";
  };
  backpackComponents = backpackProject.packages."backpack-multi-instance".components;
  penanceBackpackReal = backpackComponents."exe:list-user";
  backpackChecks = import ../../backpack.nix {
    inherit (pkgs) lib;
    inherit pkgs penanceLib;
    repent = repentTool;
  };
  # The same checks with a newer GHC and Cabal.
  ghc914Checks =
    let
      arguments = {
        inherit (pkgs) lib;
        inherit pkgs penanceLib;
        lockFile = "penance-9.14.lock";
      };
      backpack = import ../../backpack.nix (arguments // { repent = repentTool; });
      generated = import ../../generated-modules.nix arguments;
    in
    {
      component = pkgs.linkFarm "penance-ghc-9_14" {
        inherit (backpack) layers mixins;
        generated = generated.component;
        setup = generated.setup.component;
      };
      module = pkgs.linkFarm "penance-ghc-9_14-dyndrv" {
        backpack = backpack.modules;
        dependencies = import ../../module-dependencies.nix arguments;
        generated = generated.module;
        setup = generated.setup.module;
      };
    };
  penanceGhc914 = ghc914Checks.component;
  penanceGhc914Dyndrv = ghc914Checks.module;
  penanceBackpackProjection = backpackChecks.projection;
  penanceBackpackMixins = backpackChecks.mixins;
  penanceBackpackLayers = backpackChecks.layers;
  penanceBackpackModules = backpackChecks.modules;
  penanceCustomSetup =
    (import ../../generated-modules.nix {
      inherit penanceLib pkgs;
      inherit (pkgs) lib;
    }).setup.component;
  penanceGeneratedModules =
    (import ../../generated-modules.nix {
      inherit penanceLib pkgs;
      inherit (pkgs) lib;
    }).component;
  penanceBackpackRebuildMatrix = backpackChecks.rebuildMatrix;
  # One indefinite library, two implementations, two programs.
  penanceBackpackInstances = pkgs.runCommand "penance-backpack-instances" { } ''
    mkdir -p "$out"
    ${backpackComponents."exe:list-user"}/bin/list-user > "$out/list-user.txt"
    ${backpackComponents."exe:tagged-user"}/bin/tagged-user > "$out/tagged-user.txt"
    grep -qx 0 "$out/list-user.txt"
    test -s "$out/tagged-user.txt"
    ls ${backpackComponents.lib}/lib/interfaces | grep -q .
  '';
  penanceCrossHaskellGhc =
    crossHaskellGhcFor
      haskellNixCrossAarch64.buildPackages.haskell.compiler.${crossHaskellCompilerAttr};
  # penanceProject calls `ghc` and `ghc-pkg`; a cross GHC prefixes both.
  crossCompilerPackages.ghc = pkgs.symlinkJoin {
    name = "cross-ghc-unprefixed";
    paths = [ penanceCrossHaskellGhc ];
    postBuild = ''
      for tool in ghc ghc-pkg; do
        ln -sf "$out/bin/${crossHaskellTarget}-$tool" "$out/bin/$tool"
      done
    '';
  };
  crossHelloProject = penanceProject {
    src = crossHelloSrc;
    compiler = "ghc-9.12.3";
    index-state = "2026-02-01T00:00:00Z";
    mode = "component";
    compilerPackages = crossCompilerPackages;
    ghcOptions = [ "-fllvm" ];
  };
  mkCrossExecutableManifest =
    name: root: metadata:
    pkgs.runCommand name
      {
        nativeBuildInputs = [
          pkgs.file
          pkgs.findutils
          pkgs.gnugrep
        ];
      }
      ''
        mkdir -p "$out/bin"
        exe="$(find ${root}/bin -maxdepth 1 -type f -perm -0100 | head -n 1)"
        test -n "$exe"
        cp "$exe" "$out/bin/cross-hello"
        ${assertCrossHelloElf}
        ${writeMetadataJson metadata}
      '';
  penanceHaskellAarch64LinuxReal =
    mkCrossExecutableManifest "penance-haskell-aarch64-linux-real"
      crossHelloProject.packages."cross-hello".components."exe:cross-hello"
      {
        schema = "penance/haskell-cross/1";
        target = crossHaskellTarget;
        compiler = crossHaskellCompilerName;
        source = "penanceProject";
      };
in
{
  inherit
    penanceBenchShellGhc
    penanceBenchComponent
    penanceBenchModule
    penanceBenchLockProject
    penanceBenchSurface
    penanceBenchLibViaLock
    penanceBenchViaLock
    penanceBenchTestViaLock
    penanceBenchBenchmarkViaLock
    penanceBenchDevShell
    penanceBenchO1LockProject
    penanceBenchO1ViaLock
    penanceSimpleLibLockProject
    penanceSimpleLibViaLock
    cSourcesProject
    cSourcesExecutable
    penanceCSources
    penanceDependencyInputs
    penanceLockExternalProject
    penanceLockExternalViaLock
    localThDependencyProject
    localThConsumer
    penanceLocalThDependency
    multiInstanceExternalProject
    multiInstanceEnabled
    multiInstanceDisabled
    penanceMultiInstanceExternal
    mkPenanceModuleGranularBench
    runBenchChecks
    penanceBenchChecks
    mkLibraryManifest
    mkShellProof
    mkCrossExecutableManifest
    penanceProject
    penanceBackpackInstances
    penanceBackpackLayers
    penanceBackpackModules
    penanceBackpackMixins
    penanceBackpackProjection
    penanceCustomSetup
    penanceGhc914
    penanceGhc914Dyndrv
    penanceGeneratedModules
    penanceBackpackRebuildMatrix
    mkVariantBundle
    penanceHackageStateVar
    penanceStackageStateVar
    penanceBenchShell
    penanceBackpackReal
    penanceCrossHaskellGhc
    penanceHaskellAarch64LinuxReal
    ;
}
