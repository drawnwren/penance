{
  benchHpkgs,
  benchSrc,
  hsBootThSrc,
  loweredProject,
  moduleCutoff30Src,
  penanceBenchViaLock,
  penanceLib,
  penanceProject,
  pkgs,
  plannerBin,
  system,
  ...
}:
let
  probePlannerPayload = ../../../../tests/probes/planner-payload.txt;
  probeAddPathPayload = ../../../../tests/probes/add-path-payload.txt;
  probeDeterminismSalt = pkgs.lib.replaceStrings [ "\n" "\r" ] [ "" "" ] (
    builtins.readFile ../../../../tests/probes/determinism-salt.txt
  );
  caCutoffToySrc = ../../../../tests/probes/ca-cutoff-toy;
  recursiveNixConfig = pkgs.writeTextDir "nix.conf" ''
    experimental-features = nix-command flakes ca-derivations dynamic-derivations recursive-nix
  '';
  mkPenanceProbePlanner =
    name:
    {
      corruptChildJson ? false,

      childName ? "penance-probe-planner",
      plannerRunSalt ? "",
      messageSuffix ? "",
    }:
    pkgs.runCommand name
      {
        __contentAddressed = true;
        outputHashMode = "text";
        outputHashAlgo = "sha256";
        requiredSystemFeatures = [ "recursive-nix" ];
        NIX_CONF_DIR = recursiveNixConfig;
        PENANCE_PROBE_PLANNER_SALT = plannerRunSalt;
      }
      ''
        set -euo pipefail
        nix_bin=${pkgs.nix}/bin/nix
        message="$(cat ${probePlannerPayload})"
        ${
          if messageSuffix != "" then
            ''
              message="$message ${messageSuffix}"
            ''
          else
            ""
        }

        child_json="$TMPDIR/penance-probe-child.json"
        case "$message" in
          *\"*|*\\*)
            echo "probe payload contains characters not supported by the JSON emitter" >&2
            exit 1
            ;;
        esac

        ${
          if corruptChildJson then
            ''
              printf '{ "name": "${childName}", "outputs": ' > "$child_json"
            ''
          else
            ''
                draft_json="$TMPDIR/penance-probe-child-draft.json"
                child_err="$TMPDIR/penance-probe-child.err"
                cat > "$draft_json" <<JSON
              {
                "name": "${childName}",
                "system": "${system}",
                "builder": "${pkgs.bash}/bin/bash",
                "args": ["-euc", "printf \"%s\\\\n\" \"\$message\" > \"\$out\""],
                "env": {
                  "builder": "${pkgs.bash}/bin/bash",
                  "name": "${childName}",
                  "system": "${system}",
                  "message": "$message"
                },
                "inputs": {
                  "drvs": {
                    "${builtins.baseNameOf pkgs.bash.drvPath}": {
                      "dynamicOutputs": {},
                      "outputs": ["out"]
                    }
                  },
                  "srcs": []
                },
                "outputs": {"out": {}},
                "version": 4
              }
              JSON

                if "$nix_bin" derivation add < "$draft_json" > "$TMPDIR/unexpected-child-drv" 2> "$child_err"; then
                  echo "draft child JSON unexpectedly added without a canonical output path" >&2
                  exit 1
                fi
                child_out="$(sed -n "s/.*should be '\([^']*\)'.*/\1/p" "$child_err" | head -n 1)"
                test -n "$child_out"
                child_out_name="''${child_out#/nix/store/}"

              cat > "$child_json" <<JSON
              {
                "name": "${childName}",
                "system": "${system}",
                "builder": "${pkgs.bash}/bin/bash",
                "args": ["-euc", "printf \"%s\\\\n\" \"\$message\" > \"\$out\""],
                "env": {
                  "builder": "${pkgs.bash}/bin/bash",
                  "name": "${childName}",
                  "out": "$child_out",
                  "system": "${system}",
                  "message": "$message"
                },
                "inputs": {
                  "drvs": {
                    "${builtins.baseNameOf pkgs.bash.drvPath}": {
                      "dynamicOutputs": {},
                      "outputs": ["out"]
                    }
                  },
                  "srcs": []
                },
                "outputs": {"out": {"path": "$child_out_name"}},
                "version": 4
              }
              JSON
            ''
        }

        child_drv="$("$nix_bin" derivation add < "$child_json")"
        cp "$child_drv" "$out"
      '';
  mkPenanceAddPathPlanner =
    name:
    pkgs.runCommand name
      {
        __contentAddressed = true;
        outputHashMode = "text";
        outputHashAlgo = "sha256";
        requiredSystemFeatures = [ "recursive-nix" ];
        NIX_CONF_DIR = recursiveNixConfig;
      }
      ''
        set -euo pipefail
        nix_bin=${pkgs.nix}/bin/nix
        payload="$(cat ${probeAddPathPayload})"
        case "$payload" in
          *\"*|*\\*)
            echo "add-path probe payload contains characters not supported by the JSON emitter" >&2
            exit 1
            ;;
        esac

        added_source="$TMPDIR/penance-added-source.txt"
        printf "%s\n" "$payload" > "$added_source"
        added_path="$("$nix_bin" store add-path "$added_source")"
        added_name="''${added_path#/nix/store/}"
        draft_json="$TMPDIR/penance-add-path-child-draft.json"
        child_json="$TMPDIR/penance-add-path-child.json"
        child_err="$TMPDIR/penance-add-path-child.err"
        cat > "$draft_json" <<JSON
        {
          "name": "penance-add-path-planner",
          "system": "${system}",
          "builder": "${pkgs.bash}/bin/bash",
          "args": ["-euc", "IFS= read -r line < \"\$src\"; printf \"%s\\\\n\" \"\$line\" > \"\$out\""],
          "env": {
            "builder": "${pkgs.bash}/bin/bash",
            "name": "penance-add-path-planner",
            "src": "$added_path",
            "system": "${system}"
          },
          "inputs": {
            "drvs": {
              "${builtins.baseNameOf pkgs.bash.drvPath}": {
                "dynamicOutputs": {},
                "outputs": ["out"]
              }
            },
            "srcs": ["$added_name"]
          },
          "outputs": {"out": {}},
          "version": 4
        }
        JSON

        if "$nix_bin" derivation add < "$draft_json" > "$TMPDIR/unexpected-add-path-child-drv" 2> "$child_err"; then
          echo "draft add-path child JSON unexpectedly added without a canonical output path" >&2
          exit 1
        fi
        child_out="$(sed -n "s/.*should be '\([^']*\)'.*/\1/p" "$child_err" | head -n 1)"
        test -n "$child_out"
        child_out_name="''${child_out#/nix/store/}"

        cat > "$child_json" <<JSON
        {
          "name": "penance-add-path-planner",
          "system": "${system}",
          "builder": "${pkgs.bash}/bin/bash",
          "args": ["-euc", "IFS= read -r line < \"\$src\"; printf \"%s\\\\n\" \"\$line\" > \"\$out\""],
          "env": {
            "builder": "${pkgs.bash}/bin/bash",
            "name": "penance-add-path-planner",
            "out": "$child_out",
            "src": "$added_path",
            "system": "${system}"
          },
          "inputs": {
            "drvs": {
              "${builtins.baseNameOf pkgs.bash.drvPath}": {
                "dynamicOutputs": {},
                "outputs": ["out"]
              }
            },
            "srcs": ["$added_name"]
          },
          "outputs": {"out": {"path": "$child_out_name"}},
          "version": 4
        }
        JSON

        child_drv="$("$nix_bin" derivation add < "$child_json")"
        cp "$child_drv" "$out"
      '';
  penanceProbePlanner = mkPenanceProbePlanner "penance-probe-planner.drv" { };
  penanceProbePlannerCorrupt = mkPenanceProbePlanner "penance-probe-planner-corrupt.drv" {
    corruptChildJson = true;
  };
  penanceProbePlannerDeterminismA = mkPenanceProbePlanner "penance-probe-planner-determinism.drv" {
    childName = "penance-probe-planner-determinism";
    plannerRunSalt = "${probeDeterminismSalt}-a";
  };
  penanceProbePlannerDeterminismB = mkPenanceProbePlanner "penance-probe-planner-determinism.drv" {
    childName = "penance-probe-planner-determinism";
    plannerRunSalt = "${probeDeterminismSalt}-b";
  };
  penanceProbePlannerDeterminismBadA =
    mkPenanceProbePlanner "penance-probe-planner-determinism-bad.drv"
      {
        childName = "penance-probe-planner-determinism-bad";
        plannerRunSalt = "${probeDeterminismSalt}-bad-a";
        messageSuffix = "${probeDeterminismSalt}-bad-a";
      };
  penanceProbePlannerDeterminismBadB =
    mkPenanceProbePlanner "penance-probe-planner-determinism-bad.drv"
      {
        childName = "penance-probe-planner-determinism-bad";
        plannerRunSalt = "${probeDeterminismSalt}-bad-b";
        messageSuffix = "${probeDeterminismSalt}-bad-b";
      };
  penanceProbePlannerConsumer =
    let
      childOut = builtins.outputOf (builtins.unsafeDiscardOutputDependency penanceProbePlanner.outPath) "out";
    in
    pkgs.runCommand "penance-probe-planner-consumer" { } ''
      mkdir -p "$out"
      cp ${childOut} "$out/payload.txt"
      grep -q "hello dynamic child" "$out/payload.txt"
    '';
  penanceAddPathPlanner = mkPenanceAddPathPlanner "penance-add-path-planner.drv";
  penanceAddPathConsumer =
    let
      childOut = builtins.outputOf (builtins.unsafeDiscardOutputDependency penanceAddPathPlanner.outPath) "out";
    in
    pkgs.runCommand "penance-add-path-consumer" { } ''
      mkdir -p "$out"
      cp ${childOut} "$out/payload.txt"
      grep -q "hello recursive add-path" "$out/payload.txt"
    '';
  mkCaCutoffToy =
    srcRoot:
    let
      mkModule =
        moduleName: srcFile: depIfaces:
        pkgs.runCommand "penance-ca-toy-${moduleName}"
          {
            __contentAddressed = true;
            outputHashMode = "recursive";
            outputHashAlgo = "sha256";
            outputs = [
              "out"
              "hi"
              "o"
            ];
            nativeBuildInputs = [
              pkgs.coreutils
              pkgs.gnugrep
              pkgs.gnused
            ];
          }
          ''
            set -euo pipefail
            mkdir -p "$out" "$hi" "$o"
            echo "penance-ca-toy-${moduleName}" > "$out/stamp"
            cp ${srcFile} source.toy
            grep '^decl:' source.toy | sed 's/[[:space:]]\+$//' > "$hi/interface.txt"
            cat source.toy > "$o/object.txt"
            ${pkgs.lib.concatMapStringsSep "\n" (depIface: ''
              test -f ${depIface}/interface.txt
              cat ${depIface}/interface.txt >> "$hi/interface.txt"
              cat ${depIface}/interface.txt >> "$o/object.txt"
            '') depIfaces}
            echo "compiled penance-ca-toy-${moduleName}" >&2
          '';
    in
    rec {
      a = mkModule "A" (srcRoot + "/A.toy") [ ];
      b = mkModule "B" (srcRoot + "/B.toy") [ a.hi ];
      c = mkModule "C" (srcRoot + "/C.toy") [ b.hi ];
      link =
        pkgs.runCommand "penance-ca-toy-link"
          {
            nativeBuildInputs = [
              pkgs.coreutils
            ];
          }
          ''
            set -euo pipefail
            mkdir -p "$out"
            cat ${a.o}/object.txt ${b.o}/object.txt ${c.o}/object.txt > "$out/linked.txt"
            echo "linked penance-ca-toy" >&2
          '';
    };
  penanceCaCutoffToy = (mkCaCutoffToy caCutoffToySrc).link;
  # Program builds through penanceProject's public module mode.
  mkModuleProgram =
    src: package: component:
    (penanceProject {
      inherit src;
      mode = "module";
    }).packages.${package}.components.${component};
  penanceBenchDyndrv = mkModuleProgram benchSrc "penance-bench" "exe:penance-bench";
  penanceBenchDyndrvPlanner = penanceBenchDyndrv.planner;
  penanceBenchDyndrvPlannerRepeat = penanceBenchDyndrv.mkPlanner "penance-bench-dyndrv-planner-repeat.drv";
  penanceModuleCutoff30Dyndrv =
    mkModuleProgram moduleCutoff30Src "module-cutoff-thirty"
      "exe:module-cutoff-30";
  penanceModuleCutoff30DyndrvPlanner = penanceModuleCutoff30Dyndrv.planner;
  penanceHsBootThDyndrv = mkModuleProgram hsBootThSrc "hs-boot-th" "exe:hs-boot-th";
  penanceHsBootThDyndrvPlanner = penanceHsBootThDyndrv.planner;
  # Component and module granularity must produce equivalent programs. Kept out
  # of the timed targets, which build one program each.
  penanceGranularityEquivalence = pkgs.runCommand "penance-granularity-equivalence" { } ''
    mkdir -p "$out"
    ${penanceBenchViaLock}/bin/penance-bench > "$out/component.txt"
    ${penanceBenchDyndrv}/bin/penance-bench > "$out/module.txt"
    cmp "$out/component.txt" "$out/module.txt"
    grep -q "generated:penance-bench" "$out/module.txt"
    ${penanceModuleCutoff30Dyndrv}/bin/module-cutoff-30 | grep -q "cutoff-30:"
  '';
  penanceCustomSetupDyndrv =
    (import ../../generated-modules.nix {
      inherit penanceLib pkgs;
      inherit (pkgs) lib;
    }).setup.module;
  penanceGeneratedModulesDyndrv =
    (import ../../generated-modules.nix {
      inherit penanceLib pkgs;
      inherit (pkgs) lib;
    }).module;
  penanceModuleDependencies = import ../../module-dependencies.nix {
    inherit (pkgs) lib;
    inherit pkgs penanceLib;
  };
  penanceSameAsCabalModule = import ../../same-as-cabal.nix {
    mode = "module";
    inherit (pkgs) lib;
    inherit pkgs penanceLib;
  };
  penanceDyndrvEmissionProof =
    pkgs.runCommand "penance-dyndrv-emission-proof"
      {
        requiredSystemFeatures = [ "recursive-nix" ];
        NIX_CONF_DIR = penanceBenchDyndrv.recursiveNixConfig;
        nativeBuildInputs = penanceBenchDyndrv.plannerInputs ++ [
          pkgs.diffutils
          pkgs.gnugrep
          pkgs.jq
        ];
      }
      ''
        set -euo pipefail
        max_planner_ms=2000
        ${penanceBenchDyndrv.emitRoot}

        start_ns="$(date +%s%N)"
        emit_root "$TMPDIR/timed" "$TMPDIR/root-timed.drv"
        end_ns="$(date +%s%N)"
        planner_ms=$(((end_ns - start_ns) / 1000000))
        if [ "$planner_ms" -ge "$max_planner_ms" ]; then
          echo "dyndrv planner took ''${planner_ms}ms, expected < ''${max_planner_ms}ms" >&2
          exit 1
        fi

        emit_root "$TMPDIR/repeat" "$TMPDIR/root-repeat.drv"
        cmp "$TMPDIR/root-timed.drv" "$TMPDIR/root-repeat.drv"
        cmp "$TMPDIR/root-timed.drv" ${penanceBenchDyndrvPlanner}
        cmp ${penanceBenchDyndrvPlanner} ${penanceBenchDyndrvPlannerRepeat}

        mkdir -p "$out"
        cp "$TMPDIR/root-timed.drv" "$out/root.drv"
        module_count="$(grep -o 'penance-dyndrv-module-' "$out/root.drv" | wc -l | tr -d ' ')"
        test "$module_count" -eq 11
        jq -n \
          --argjson plannerMs "$planner_ms" \
          --argjson maxPlannerMs "$max_planner_ms" \
          --argjson modules "$module_count" \
          '{
            schema: "penance/dyndrv-emission-proof/1",
            plannerMs: $plannerMs,
            maxPlannerMs: $maxPlannerMs,
            moduleDrvs: $modules,
            converged: true
          }' > "$out/proof.json"
      '';
in
{
  packages = {
    inherit
      penanceAddPathConsumer
      penanceAddPathPlanner
      penanceBenchDyndrv
      penanceBenchDyndrvPlanner
      penanceCaCutoffToy
      penanceCustomSetupDyndrv
      penanceDyndrvEmissionProof
      penanceGeneratedModulesDyndrv
      penanceGranularityEquivalence
      penanceHsBootThDyndrv
      penanceHsBootThDyndrvPlanner
      penanceModuleCutoff30Dyndrv
      penanceModuleCutoff30DyndrvPlanner
      penanceModuleDependencies
      penanceProbePlanner
      penanceProbePlannerConsumer
      penanceProbePlannerCorrupt
      penanceProbePlannerDeterminismA
      penanceProbePlannerDeterminismB
      penanceProbePlannerDeterminismBadA
      penanceProbePlannerDeterminismBadB
      penanceSameAsCabalModule
      ;
  };
  scope = { };
}
