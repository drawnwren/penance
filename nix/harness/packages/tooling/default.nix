{
  benchHpkgs,
  benchSrc,
  cSourcesSrc,
  ghcWasm,
  hpkgs,
  toolHpkgs,
  lockExternalSrc,
  localThDependencySrc,
  multiInstanceExternalSrc,
  pkgs,
  repentCabalDir,
  repentCabalIndexState,
  simpleLibSrc,
  system,
  ...
}:
let
  plannerBin = toolHpkgs.mkDerivation {
    pname = "penance-planner";
    version = "0.1.0.0";
    src = ../../../../planner-bin;
    isLibrary = true;
    isExecutable = true;
    libraryHaskellDepends = with toolHpkgs; [
      base
      Cabal
      bytestring
      containers
      directory
      filepath
      process
      transformers
    ];
    executableHaskellDepends = with toolHpkgs; [
      async
      base
      Cabal
      bytestring
      containers
      directory
      filepath
      process
      time
      transformers
    ];
    testHaskellDepends = with toolHpkgs; [
      base
      Cabal
      containers
      directory
      filepath
      tasty
      tasty-hunit
    ];
    postInstall = ''
      mkdir -p "$out/share/penance-tests"
      cp dist/test/*.log "$out/share/penance-tests/"
    '';
    mainProgram = "repent";
  };
  repentTool = pkgs.writeShellApplication {
    name = "repent";
    runtimeInputs = [
      pkgs.cabal-install
      pkgs.cabal2nix
      hpkgs.ghc
      pkgs.nix
    ];
    text = ''
      export CABAL_DIR=${repentCabalDir}
      export PENANCE_INDEX_STATE=''${PENANCE_INDEX_STATE:-${repentCabalIndexState}}
      exec ${plannerBin}/bin/repent "$@"
    '';
  };
  penanceDocs =
    pkgs.runCommand "penance-docs"
      {
        nativeBuildInputs = [
          pkgs.mdbook
          pkgs.mdbook-mermaid
        ];
      }
      ''
        book_root="$TMPDIR/penance-book"
        cp -R ${../../../..}/. "$book_root"
        chmod -R u+w "$book_root"
        mdbook-mermaid install "$book_root"
        mdbook build "$book_root" --dest-dir "$out"
      '';
  ghcWasmPlanner =
    pkgs.runCommand "penance-planner-ghc-wasm-0.1.0"
      {
        nativeBuildInputs = [
          ghcWasm.packages.${system}.all_9_10
          pkgs.perl
        ];
      }
      ''
        mkdir build "$out"
        wasm32-wasi-ghc \
          -O2 \
          -Wall \
          -i${../../../../planner-bin/src} \
          -odir build \
          -hidir build \
          -optl-Wl,--allow-undefined \
          -o build/planner.wasm \
          ${../../../../planner-bin/src/WasmBuiltinMain.hs}
        wasm-opt -Oz build/planner.wasm -o build/optimized.wasm
        # Nix allows 20,000 function-table entries; the Cabal parser needs more.
        wasm-tools print build/optimized.wasm > build/optimized.wat
        perl ${../../../tools/split-wasm-table.pl} < build/optimized.wat > build/split.wat
        wasm-tools parse build/split.wat -o "$out/planner.wasm"
        wasm-tools validate "$out/planner.wasm"
      '';
  # GHC changes its interface format between series and reads only its own, so
  # there is one canonicalizer per supported series.
  ifaceCanonicalizerWasm = {
    "9.12" = ../../../iface-canonicalizer-9.12.wasm;
    "9.14" = ../../../iface-canonicalizer-9.14.wasm;
  };
  ghcWasmIfaceCanonicalizerBuilt =
    pkgs.runCommand "penance-iface-canonicalizer-ghc-wasm-built-0.1.0" { }
      (
        pkgs.lib.concatMapStrings (
          series:
          let
            toolchain = ghcWasm.packages.${system}."all_${pkgs.lib.replaceStrings [ "." ] [ "_" ] series}";
          in
          ''
            mkdir -p build-${series} "$out"
            (
              export PATH="${toolchain}/bin:$PATH"

              # GHC links packages in the order of the package cache, and the
              # toolchain's cache has the order of the file system it was unpacked on.
              global="$(wasm32-wasi-ghc --print-global-package-db)"
              packages="$PWD/packages-${series}"
              wasm32-wasi-ghc-pkg init "$packages"
              for conf in "$global"/*.conf; do
                sed "s|\''${pkgroot}|$(dirname "$global")|g" "$conf" > package.conf
                wasm32-wasi-ghc-pkg --global-package-db="$packages" register --force package.conf
              done

              wasm32-wasi-ghc \
                -clear-package-db \
                -package-db "$packages" \
                -O2 \
                -Wall \
                -package ghc \
                -package directory \
                -odir build-${series} \
                -hidir build-${series} \
                -o build-${series}/penance-iface-canon.wasm \
                ${../../../../planner-bin/src/IfaceCanonMain.hs}
              wasm-opt -Oz build-${series}/penance-iface-canon.wasm -o "$out/iface-canonicalizer-${series}.wasm"
            )
          ''
        ) (builtins.attrNames ifaceCanonicalizerWasm)
      );
  # Machine code, so that wasmtime does not compile the module in every build.
  # Naming the target keeps out instructions that only the building machine has.
  ifaceCanonicalizerNative = pkgs.runCommand "penance-iface-canonicalizer-native" { } (
    ''
      export HOME="$TMPDIR"
      mkdir "$out"
    ''
    + pkgs.lib.concatStrings (
      pkgs.lib.mapAttrsToList (series: wasm: ''
        ${pkgs.wasmtime}/bin/wasmtime compile \
          --target ${pkgs.stdenv.hostPlatform.rust.rustcTarget} \
          ${wasm} -o "$out/${series}.cwasm"
      '') ifaceCanonicalizerWasm
    )
  );
  ghcWasmIfaceCanonicalizer = pkgs.writeShellApplication {
    name = "penance-iface-canon";
    text = ''
      version=
      previous=
      for argument in "$@"; do
        if [ "$previous" = --expect-version ]; then
          version="$argument"
        fi
        previous="$argument"
      done
      case "$version" in
    ''
    + pkgs.lib.concatStrings (
      pkgs.lib.mapAttrsToList (series: _wasm: ''
        ${
          pkgs.lib.replaceStrings [ "." ] [ "" ] series
        }[0-9]*) module=${ifaceCanonicalizerNative}/${series}.cwasm ;;
      '') ifaceCanonicalizerWasm
    )
    + ''
        *)
          echo "penance-iface-canon: no canonicalizer for GHC interface version '$version'; supported GHC series: ${pkgs.lib.concatStringsSep ", " (builtins.attrNames ifaceCanonicalizerWasm)}" >&2
          exit 1
          ;;
      esac
      if [ -n "''${TMPDIR:-}" ]; then
        export HOME="$TMPDIR"
        export XDG_CACHE_HOME="$TMPDIR/.cache"
      fi
      exec ${pkgs.wasmtime}/bin/wasmtime run --allow-precompiled --dir / "$module" "$@"
    '';
  };
  penanceIfaceCanonicalizerProof =
    pkgs.runCommand "penance-iface-canonicalizer-proof"
      {
        nativeBuildInputs = [
          ghcWasmIfaceCanonicalizer
          pkgs.gawk
          pkgs.gnugrep
        ];
      }
      ''
        fixture=${../../../../tests/fixtures/iface-canonicalizer}

        compile_case() {
          ghc="$1"
          source="$2"
          case_dir="$3"
          mkdir -p "$case_dir"
          cp "$source" "$case_dir/IfaceSubject.hs"
          "$ghc" \
            -O0 \
            -fomit-interface-pragmas \
            -fignore-interface-pragmas \
            -fhide-source-paths \
            -fforce-recomp \
            -c "$case_dir/IfaceSubject.hs" \
            -odir "$case_dir" \
            -hidir "$case_dir"
        }

        prove_version() {
          ghc="$1"
          compiler_version="$("$ghc" --numeric-version)"
          label="ghc-$compiler_version"
          iface_version="$(printf '%s' "$compiler_version" | tr -d .)"
          case "$iface_version" in
            ""|*[!0-9]*)
              echo "$label: cannot derive interface version from GHC $compiler_version" >&2
              exit 1
              ;;
          esac
          root="$TMPDIR/$label"
          canon="$root/canonical"

          compile_case "$ghc" "$fixture/Baseline.hs" "$root/baseline"
          compile_case "$ghc" "$fixture/BodyEdit.hs" "$root/body-edit"
          compile_case "$ghc" "$fixture/ApiEdit.hs" "$root/api-edit"
          mkdir -p "$canon" "$root/consumer"

          if cmp -s "$root/baseline/IfaceSubject.hi" "$root/body-edit/IfaceSubject.hi"; then
            echo "$label: raw interfaces unexpectedly ignored a body edit" >&2
            exit 1
          fi

          penance-iface-canon \
            --input "$root/baseline/IfaceSubject.hi" \
            --output "$canon/IfaceSubject.hi" \
            --expect-version "$iface_version"
          penance-iface-canon \
            --input "$root/baseline/IfaceSubject.hi" \
            --output "$canon/IfaceSubject-again.hi" \
            --expect-version "$iface_version"
          penance-iface-canon \
            --input "$root/body-edit/IfaceSubject.hi" \
            --output "$canon/IfaceSubject-body.hi" \
            --expect-version "$iface_version"
          penance-iface-canon \
            --input "$root/api-edit/IfaceSubject.hi" \
            --output "$canon/IfaceSubject-api.hi" \
            --expect-version "$iface_version"
          penance-iface-canon \
            --input "$root/baseline/IfaceSubject.hi" \
            --output "$canon/IfaceSubject-dep-a.hi" \
            --expect-version "$iface_version" \
            --dependency-interface /nix/store/00000000000000000000000000000000-dep-a
          penance-iface-canon \
            --input "$root/baseline/IfaceSubject.hi" \
            --output "$canon/IfaceSubject-dep-b.hi" \
            --expect-version "$iface_version" \
            --dependency-interface /nix/store/00000000000000000000000000000000-dep-b
          penance-iface-canon \
            --input "$root/baseline/IfaceSubject.hi" \
            --output "$canon/IfaceSubject-deps-ab.hi" \
            --expect-version "$iface_version" \
            --dependency-interface /nix/store/00000000000000000000000000000000-dep-a \
            --dependency-interface /nix/store/00000000000000000000000000000000-dep-b
          penance-iface-canon \
            --input "$root/baseline/IfaceSubject.hi" \
            --output "$canon/IfaceSubject-deps-ba.hi" \
            --expect-version "$iface_version" \
            --dependency-interface /nix/store/00000000000000000000000000000000-dep-b \
            --dependency-interface /nix/store/00000000000000000000000000000000-dep-a

          cmp "$canon/IfaceSubject.hi" "$canon/IfaceSubject-again.hi"
          cmp "$canon/IfaceSubject.hi" "$canon/IfaceSubject-body.hi"
          if cmp -s "$canon/IfaceSubject.hi" "$canon/IfaceSubject-api.hi"; then
            echo "$label: API edit did not change the canonical interface" >&2
            exit 1
          fi
          if cmp -s "$canon/IfaceSubject-dep-a.hi" "$canon/IfaceSubject-dep-b.hi"; then
            echo "$label: dependency interface change did not propagate" >&2
            exit 1
          fi
          cmp "$canon/IfaceSubject-deps-ab.hi" "$canon/IfaceSubject-deps-ba.hi"

          "$ghc" --show-iface "$canon/IfaceSubject.hi" > "$root/show-iface.txt"
          awk '
            /^exports:$/ { in_exports = 1; next }
            /^module dependencies:/ { in_exports = 0 }
            in_exports { print }
          ' "$root/show-iface.txt" > "$root/exports.txt"
          grep -Fx '  foo' "$root/exports.txt"
          grep -Fx "  foo'" "$root/exports.txt"
          grep -Fx '  unsigned' "$root/exports.txt"

          cp "$fixture/Consumer.hs" "$root/consumer/Consumer.hs"
          cp "$canon/IfaceSubject.hi" "$root/consumer/IfaceSubject.hi"
          (
            cd "$root/consumer"
            "$ghc" \
              -O0 \
              -fomit-interface-pragmas \
              -fignore-interface-pragmas \
              -fhide-source-paths \
              -c Consumer.hs \
              -odir . \
              -hidir .
          )

          if penance-iface-canon \
            --input "$root/baseline/IfaceSubject.hi" \
            --output "$root/wrong-version.hi" \
            --expect-version wrong; then
            echo "$label: wrong producer version was accepted" >&2
            exit 1
          fi
        }

        prove_version ${hpkgs.ghc}/bin/ghc
        prove_version ${pkgs.haskell.compiler.ghc9141}/bin/ghc

        mkdir -p "$out"
        printf '%s\n' \
          'GHC-Wasm canonicalizer proof passed for every configured native GHC.' \
          > "$out/proof.txt"
      '';
  # Compiles the same modules one at a time and in parallel with the flags the
  # builders use, and requires every interface and object file to be identical.
  penanceParallelDeterminismProof = pkgs.runCommand "penance-parallel-determinism-proof" { } ''
    cp -R ${../../../../tests/fixtures/parallel-determinism} source
    cd source
    compile() {
      mkdir ../build
      (
        NIX_BUILD_CORES="$2"
        shift 2
        "$ghc" --make -no-link ${penanceLib.parallelMakeFlags} \
          "$@" -this-unit-id proof -dynamic-too -outputdir ../build ./*.hs
      )
      mv ../build "../$1"
    }
    for ghc in ${pkgs.haskell.compiler.ghc9123}/bin/ghc ${pkgs.haskell.compiler.ghc9141}/bin/ghc; do
      version="$("$ghc" --numeric-version)"
      for level in 0 1; do
        compile "serial-$version-$level" 1 "-O$level"
        for run in 1 2 3; do
          compile "parallel-$version-$level-$run" 4 "-O$level"
          diff -r "../serial-$version-$level" "../parallel-$version-$level-$run"
        done
      done
    done
    mkdir -p "$out"
    echo 'Parallel and serial compiles are identical.' > "$out/proof.txt"
  '';
  penanceLib = import ../../../lib.nix {
    inherit pkgs;
    inherit (pkgs) lib;
    plannerWasm = ../../../planner.wasm;
    penancePlanner = plannerBin;
    ifaceCanonicalizer = ghcWasmIfaceCanonicalizer;
    repent = repentTool;
  };
  loweredLockFixtures = builtins.fromJSON (
    builtins.readFile ../../../../tests/fixtures/lowered-locks.json
  );
  # Reads the project's `.cabal` files and sources with the committed Wasm.
  loweredProject =
    src:
    penanceLib.lowerProject {
      inherit src;
      lockText = builtins.readFile (src + "/penance.lock");
    };
  lowererFixtures = {
    c-sources = cSourcesSrc;
    simple-lib = simpleLibSrc;
    lock-external = lockExternalSrc;
    penance-bench = benchSrc;
    local-th-dependency = localThDependencySrc;
    multi-instance-external = multiInstanceExternalSrc;
  };
  # A stale lock must be refused, not lowered.
  staleLockResult = builtins.tryEval (
    builtins.deepSeq (penanceLib.lowerProject {
      src = simpleLibSrc;
      lockText = builtins.toJSON (
        simpleLibLock
        // {
          packages = map (package: package // { version = "999"; }) simpleLibLock.packages;
        }
      );
    }) true
  );
  penanceLowererWasmProvenance =
    assert pkgs.lib.all (name: loweredProject lowererFixtures.${name} == loweredLockFixtures.${name}) (
      builtins.attrNames lowererFixtures
    );
    assert !staleLockResult.success;
    pkgs.writeText "penance-lowerer-wasm-provenance.json" (
      builtins.toJSON {
        schema = "penance/lowerer-wasm-provenance/2";
        fixtures = builtins.attrNames lowererFixtures;
        result = "equal";
        negativeControl = "stale lock rejected";
      }
    );
  # Synthetic units are injected after lowering; only solver data is in a lock.
  lockExternalLowered = loweredProject lockExternalSrc;
  simpleLibLowered = loweredProject simpleLibSrc;
  simpleLibLock = builtins.fromJSON (builtins.readFile (simpleLibSrc + "/penance.lock"));
  stateVarTemplate = pkgs.lib.findFirst (
    unit: unit.source == "hackage" && unit.name == "StateVar"
  ) (throw "cache-isolation fixture needs StateVar") lockExternalLowered.externalUnits;
  lockExternalBaseId =
    (pkgs.lib.findFirst (
      unit: unit.name == "base"
    ) (throw "lock-external needs base") lockExternalLowered.externalUnits).unitId;
  stateVarA = stateVarTemplate // {
    unitId = "StateVar-1.2.2-cache-a";
    flagHash = "aaaaaaaaaaaa";
  };
  stateVarB = stateVarTemplate // {
    unitId = "StateVar-1.2.2-cache-b";
    flagHash = "bbbbbbbbbbbb";
  };
  componentQualifiedStateVarFrontend = stateVarTemplate // {
    unitId = "StateVar-1.2.2-component-frontend";
    component = "lib:frontend";
  };
  componentQualifiedStateVarBackend = stateVarTemplate // {
    unitId = "StateVar-1.2.2-component-backend";
    component = "lib:backend";
  };
  componentQualifiedStateVarMain = stateVarTemplate // {
    unitId = "StateVar-1.2.2-component-main";
    depends = stateVarTemplate.depends ++ [
      componentQualifiedStateVarFrontend.unitId
      componentQualifiedStateVarBackend.unitId
    ];
  };
  cacheIsolationComponent = builtins.head (builtins.head simpleLibLowered.packages).components;
  cacheIsolationLock = simpleLibLowered // {
    inherit (lockExternalLowered) compiler indexState;
    externalUnits =
      builtins.filter (unit: unit.source != "hackage") lockExternalLowered.externalUnits
      ++ [
        stateVarA
        stateVarB
      ];
    packages = [
      (
        (builtins.head simpleLibLowered.packages)
        // {
          components = [
            (
              cacheIsolationComponent
              // {
                unitId = "simple-lib-cache-a";
                externalDepends = [
                  lockExternalBaseId
                  stateVarA.unitId
                ];
              }
            )
            (
              cacheIsolationComponent
              // {
                name = "lib:secondary";
                unitId = "simple-lib-cache-b";
                externalDepends = [
                  lockExternalBaseId
                  stateVarB.unitId
                ];
              }
            )
          ];
        }
      )
    ];
  };
  mutateExternalFlagHash =
    unitId: flagHash: lock:
    lock
    // {
      externalUnits = map (
        unit: if unit.unitId == unitId then unit // { inherit flagHash; } else unit
      ) lock.externalUnits;
    };
  cacheIsolationProject =
    lockOverride:
    penanceLib.penanceProject {
      src = simpleLibSrc;
      hackageNix = ../../../penance-hackage;
      mode = "component";
      inherit lockOverride;
    };
  cacheBaseline = cacheIsolationProject cacheIsolationLock;
  cacheMutateA = cacheIsolationProject (
    mutateExternalFlagHash stateVarA.unitId "cccccccccccc" cacheIsolationLock
  );
  cacheMutateB = cacheIsolationProject (
    mutateExternalFlagHash stateVarB.unitId "dddddddddddd" cacheIsolationLock
  );
  componentDrvPath = project: component: project.packages.simple-lib.components.${component}.drvPath;
  danglingLock = simpleLibLock // {
    packages = map (
      package:
      package
      // {
        components = map (
          component:
          if component.name == "lib" then
            component // { externalDepends = [ "missing-unit-id" ]; }
          else
            component
        ) package.components;
      }
    ) simpleLibLock.packages;
  };
  danglingLowerResult = builtins.tryEval (
    builtins.deepSeq (penanceLib.lowerProject {
      src = simpleLibSrc;
      lockText = builtins.toJSON danglingLock;
    }) true
  );
  componentQualifiedDependencyLock = simpleLibLowered // {
    inherit (lockExternalLowered) compiler indexState;
    externalUnits =
      builtins.filter (unit: unit.source != "hackage") lockExternalLowered.externalUnits
      ++ [
        componentQualifiedStateVarFrontend
        componentQualifiedStateVarBackend
        componentQualifiedStateVarMain
      ];
    packages = [
      (
        (builtins.head simpleLibLowered.packages)
        // {
          components = map (
            component:
            component
            // {
              externalDepends =
                if component.name == "lib" then
                  [
                    lockExternalBaseId
                    componentQualifiedStateVarMain.unitId
                  ]
                else
                  component.externalDepends;
            }
          ) (builtins.head simpleLibLowered.packages).components;
        }
      )
    ];
  };
  componentQualifiedDependencyProject = penanceLib.penanceProject {
    src = simpleLibSrc;
    hackageNix = ../../../penance-hackage;
    mode = "component";
    lockOverride = componentQualifiedDependencyLock;
  };
  componentQualifiedDependencyEvaluation =
    builtins.tryEval
      componentQualifiedDependencyProject.packages.simple-lib.externalPackages.${componentQualifiedStateVarMain.unitId}.drvPath;
  penanceComponentQualifiedDependencies =
    assert componentQualifiedDependencyEvaluation.success;
    pkgs.writeText "penance-component-qualified-dependencies.json" (
      builtins.toJSON {
        schema = "penance/component-qualified-dependencies/1";
        duplicatePackageNames = "accepted";
        unitCount = 3;
      }
    );
  penanceUnitCacheIsolation =
    assert componentDrvPath cacheBaseline "lib" == componentDrvPath cacheMutateB "lib";
    assert
      componentDrvPath cacheBaseline "lib:secondary" != componentDrvPath cacheMutateB "lib:secondary";
    assert componentDrvPath cacheBaseline "lib" != componentDrvPath cacheMutateA "lib";
    assert
      componentDrvPath cacheBaseline "lib:secondary" == componentDrvPath cacheMutateA "lib:secondary";
    assert !danglingLowerResult.success;
    pkgs.writeText "penance-unit-cache-isolation.json" (
      builtins.toJSON {
        schema = "penance/unit-cache-isolation/1";
        unrelatedUnitMutation = "unchanged";
        directUnitMutation = "changed";
        danglingUnitEdge = "rejected";
      }
    );
in
{
  inherit
    plannerBin
    repentTool
    penanceDocs
    ghcWasmPlanner
    ghcWasmIfaceCanonicalizerBuilt
    ghcWasmIfaceCanonicalizer
    penanceIfaceCanonicalizerProof
    penanceParallelDeterminismProof
    penanceLib
    loweredLockFixtures
    loweredProject
    penanceLowererWasmProvenance
    penanceComponentQualifiedDependencies
    penanceUnitCacheIsolation
    ;
}
