{
  backpackSrc,
  benchSrc,
  crossHaskellCompilerAttr,
  crossHaskellCompilerName,
  crossHaskellTarget,
  crossHelloSrc,
  hackageStateVarVersion,
  haskellNixCompilerShapeFor,
  haskellNixPkgs,
  hsBootThSrc,
  mkCrossExecutableManifest,
  mkLibraryManifest,
  mkShellProof,
  moduleCutoff30Src,
  penanceCrossHaskellGhc,
  pkgs,
  runBenchChecks,
  simpleLibSrc,
  stackageResolver,
  stackageStateVarVersion,
  ...
}:
let
  mkBaselineProject =
    {
      name,
      src,
      indexState ? "2026-04-01T00:00:00Z",
      compilerNixName ? "ghc9123",
      configureArgs ? "--disable-tests --disable-benchmarks",
      # Penance compiles local code with -O0; match it unless the Penance side of
      # the row goes through Cabal and gets Cabal's default -O1.
      localGhcOptions ? [ "-O0" ],
      modules ? [ ],
      extra ? { },
    }:
    haskellNixPkgs.haskell-nix.cabalProject' (
      {
        inherit name configureArgs;
        src = haskellNixPkgs.haskell-nix.cleanSourceHaskell {
          name = "${name}-src";
          inherit src;
        };
        compiler-nix-name = compilerNixName;
        index-state = indexState;
        cabalProject = builtins.readFile (src + "/cabal.project");
        cabalProjectLocal = "";
        cabalProjectFreeze = "";
        modules = [
          {
            packages.${name} = {
              ghcOptions = localGhcOptions;
              doHaddock = false;
            };
          }
        ]
        ++ modules;
      }
      // extra
    );
  haskellNixBackpackProject = mkBaselineProject {
    name = "backpack-multi-instance";
    src = backpackSrc;
  };
  haskellNixBackpackExe =
    haskellNixBackpackProject.hsPkgs."backpack-multi-instance".components.exes."list-user";
  haskellNixSimpleProject = mkBaselineProject {
    name = "simple-lib";
    src = simpleLibSrc;
  };
  haskellNixSimpleLib = haskellNixSimpleProject.hsPkgs."simple-lib".components.library;
  haskellNixModuleCutoff30Project = mkBaselineProject {
    name = "module-cutoff-thirty";
    src = moduleCutoff30Src;
  };
  haskellNixModuleCutoff30Exe =
    haskellNixModuleCutoff30Project.hsPkgs."module-cutoff-thirty".components.exes."module-cutoff-30";
  haskellNixHsBootThProject = mkBaselineProject {
    name = "hs-boot-th";
    src = hsBootThSrc;
  };
  haskellNixHsBootThExe = haskellNixHsBootThProject.hsPkgs."hs-boot-th".components.exes."hs-boot-th";
  haskellNixHsBootThSmoke = pkgs.runCommand "haskell-nix-hs-boot-th-smoke" { } ''
    mkdir -p "$out/bin" "$out/nix-support"
    ln -s ${haskellNixHsBootThExe}/bin/hs-boot-th "$out/bin/hs-boot-th"
    "$out/bin/hs-boot-th" > "$out/output.txt"
    grep -qx "hs-boot-th:42:base:dep-v1:splice:base:dep-v1:sibling" "$out/output.txt"
    cat > "$out/nix-support/hs-boot-th-smoke.json" <<'JSON'
    {"schema":"penance/hs-boot-th-smoke/1","source":"haskell.nix","executable":"hs-boot-th"}
    JSON
  '';
  haskellNixBenchProject = mkBaselineProject {
    name = "penance-bench";
    src = benchSrc;
    indexState = "2026-02-01T00:00:00Z";
    configureArgs = "--enable-tests --enable-benchmarks";
  };
  # A committed copy of `plan-nix`, haskell.nix's counterpart of penance.lock.
  haskellNixBenchMaterializedPlan = ../../../../tests/bench/vs-haskell-nix/materialized;
  haskellNixBenchMaterializedProject = haskellNixBenchProject.appendModule {
    materialized = haskellNixBenchMaterializedPlan;
  };
  haskellNixBenchMaterializedExe =
    haskellNixBenchMaterializedProject.hsPkgs."penance-bench".components.exes."penance-bench";
  haskellNixBenchPlan = haskellNixBenchProject.plan-nix;
  haskellNixBenchPackage = haskellNixBenchProject.hsPkgs."penance-bench";
  haskellNixBenchExe = haskellNixBenchPackage.components.exes."penance-bench";
  haskellNixBenchTest = haskellNixBenchPackage.components.tests."penance-bench-test";
  haskellNixBenchBenchmark = haskellNixBenchPackage.components.benchmarks."penance-bench-benchmark";
  haskellNixBenchChecks = pkgs.runCommand "haskell-nix-bench-checks" { } ''
    mkdir -p "$out"

    test_bin="$(find ${haskellNixBenchTest}/bin -maxdepth 1 -type f -perm -0100 | head -n 1)"
    benchmark_bin="$(find ${haskellNixBenchBenchmark}/bin -maxdepth 1 -type f -perm -0100 | head -n 1)"
    test -n "$test_bin"
    test -n "$benchmark_bin"

    ${runBenchChecks "$test_bin" "$benchmark_bin"}
  '';
  # Penance builds locked Hackage units without documentation.
  matchExternal =
    library:
    library.override {
      doHaddock = false;
      doHoogle = false;
    };
  haskellNixHackageStateVarPackage = haskellNixPkgs.haskell-nix.hackage-package {
    name = "StateVar";
    version = hackageStateVarVersion;
    compiler-nix-name = "ghc9123";
    index-state = "2026-02-01T00:00:00Z";
  };
  haskellNixHackageStateVar =
    mkLibraryManifest "haskell-nix-hackage-StateVar-${hackageStateVarVersion}"
      (matchExternal haskellNixHackageStateVarPackage.components.library)
      {
        schema = "penance/hackage-package-set/1";
        package = "StateVar";
        version = hackageStateVarVersion;
        source = "haskell.nix-hackage";
      };
  haskellNixStackageStateVar =
    mkLibraryManifest "haskell-nix-stackage-${stackageResolver}-StateVar"
      (matchExternal haskellNixPkgs.haskell-nix.snapshots.${stackageResolver}.StateVar.components.library)
      {
        schema = "penance/stackage-snapshot/1";
        resolver = stackageResolver;
        package = "StateVar";
        version = stackageStateVarVersion;
        source = "haskell.nix-stackage";
      };
  haskellNixBenchDevShell = haskellNixBenchProject.shellFor {
    packages = ps: [ ps."penance-bench" ];
    withHoogle = false;
  };
  haskellNixBenchShell = mkShellProof "haskell-nix-bench-shell" haskellNixBenchDevShell;
  haskellNixBenchO1Project = haskellNixBenchProject.appendModule {
    modules = [
      { packages.penance-bench.ghcOptions = pkgs.lib.mkForce [ "-O1" ]; }
    ];
  };
  haskellNixBenchO1Exe =
    haskellNixBenchO1Project.hsPkgs."penance-bench".components.exes."penance-bench";
  haskellNixCrossHelloProject = mkBaselineProject {
    name = "cross-hello";
    src = crossHelloSrc;
    compilerNixName = crossHaskellCompilerName;
    indexState = "2026-02-01T00:00:00Z";
    modules = [
      {
        packages.cross-hello.components.exes.cross-hello = {
          ghcOptions = [ "-fllvm" ];
          setupBuildFlags = pkgs.lib.mkForce [
            "--ghc-option=-fllvm"
            "--gcc-option=-fPIC"
          ];
        };
      }
    ];
    extra = {
      compilerSelection =
        p:
        let
          baseCrossCompiler = p.haskell-nix.compiler.${crossHaskellCompilerAttr}.override {
            ghcEvalPackages = haskellNixPkgs.pkgsBuildBuild;
          };
        in
        (builtins.mapAttrs (
          _: x:
          x.override {
            ghcEvalPackages = haskellNixPkgs.pkgsBuildBuild;
          }
        ) p.haskell-nix.compiler)
        // {
          ${crossHaskellCompilerAttr} = haskellNixCompilerShapeFor baseCrossCompiler penanceCrossHaskellGhc;
        };
    };
  };
  haskellNixCrossHelloExe =
    haskellNixCrossHelloProject.projectCross.aarch64-multiplatform.hsPkgs."cross-hello".components.exes."cross-hello";
  haskellNixProjectCrossAarch64 =
    mkCrossExecutableManifest "haskell-nix-project-cross-aarch64" haskellNixCrossHelloExe
      {
        schema = "penance/haskell-cross/1";
        target = crossHaskellTarget;
        compiler = crossHaskellCompilerName;
        source = "haskell.nix-projectCross";
      };
  haskellNixBenchSurface =
    let
      packageName = haskellNixBenchPackage.identifier.name;
      packageVersion = haskellNixBenchPackage.identifier.version;
      libraryComponents = pkgs.lib.optional (haskellNixBenchPackage.components ? library) {
        package = packageName;
        component = "lib";
        kind = "library";
        unitId = haskellNixBenchPackage.components.library.identifier.unit-id;
      };
      sublibraryComponents = map (name: {
        package = packageName;
        component = "lib:${name}";
        kind = "library";
        unitId = haskellNixBenchPackage.components.sublibs.${name}.identifier.unit-id;
      }) (builtins.attrNames (haskellNixBenchPackage.components.sublibs or { }));
      executableComponents = map (name: {
        package = packageName;
        component = "exe:${name}";
        kind = "executable";
        unitId = haskellNixBenchPackage.components.exes.${name}.identifier.unit-id;
      }) (builtins.attrNames (haskellNixBenchPackage.components.exes or { }));
      testComponents = map (name: {
        package = packageName;
        component = "test:${name}";
        kind = "test-suite";
        unitId = haskellNixBenchPackage.components.tests.${name}.identifier.unit-id;
      }) (builtins.attrNames (haskellNixBenchPackage.components.tests or { }));
      benchmarkComponents = map (name: {
        package = packageName;
        component = "bench:${name}";
        kind = "benchmark";
        unitId = haskellNixBenchPackage.components.benchmarks.${name}.identifier.unit-id;
      }) (builtins.attrNames (haskellNixBenchPackage.components.benchmarks or { }));
    in
    pkgs.writeText "haskell-nix-bench-surface.json" (
      builtins.toJSON {
        source = "haskell.nix";
        packages = [
          {
            name = packageName;
            version = packageVersion;
          }
        ];
        components =
          libraryComponents
          ++ sublibraryComponents
          ++ executableComponents
          ++ testComponents
          ++ benchmarkComponents;
      }
    );
in
{
  inherit
    haskellNixBackpackProject
    haskellNixBackpackExe
    haskellNixSimpleProject
    haskellNixSimpleLib
    haskellNixModuleCutoff30Project
    haskellNixModuleCutoff30Exe
    haskellNixHsBootThProject
    haskellNixHsBootThExe
    haskellNixHsBootThSmoke
    haskellNixBenchProject
    haskellNixBenchMaterializedProject
    haskellNixBenchPlan
    haskellNixBenchMaterializedPlan
    haskellNixBenchMaterializedExe
    haskellNixBenchPackage
    haskellNixBenchExe
    haskellNixBenchTest
    haskellNixBenchBenchmark
    haskellNixBenchChecks
    haskellNixHackageStateVarPackage
    haskellNixHackageStateVar
    haskellNixStackageStateVar
    haskellNixBenchShell
    haskellNixBenchO1Project
    haskellNixBenchO1Exe
    haskellNixCrossHelloProject
    haskellNixCrossHelloExe
    haskellNixProjectCrossAarch64
    haskellNixBenchSurface
    ;
}
