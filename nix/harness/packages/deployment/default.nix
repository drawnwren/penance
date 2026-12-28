{
  benchSrc,
  haskellNixBenchExe,
  haskellNixBenchMaterializedExe,
  haskellNixBenchMaterializedPlan,
  haskellNixBenchO1Exe,
  mkVariantBundle,
  penanceBenchO1ViaLock,
  penanceBenchViaLock,
  pkgs,
  ...
}:
let
  copyClosureCache = closure: dir: ''
    mkdir -p "${dir}"
    cp ${closure}/store-paths "${dir}/store-paths"
    cp ${closure}/registration "${dir}/registration"
    cp ${closure}/total-nar-size "${dir}/total-nar-size"
  '';
  mkMscBundle =
    name: root:
    let
      closure = pkgs.closureInfo { rootPaths = [ root ]; };
    in
    pkgs.runCommand name
      {
        nativeBuildInputs = [
          pkgs.coreutils
        ];
      }
      ''
        ${copyClosureCache closure "$out/cache"}
        path_count="$(wc -l < "$out/cache/store-paths" | tr -d ' ')"
        nar_size="$(cat "$out/cache/total-nar-size")"
        test "$path_count" -gt 0
        cat > "$out/manifest.json" <<JSON
        {"schema":"penance/msc-bundle/1","root":"${root}","pathCount":$path_count,"narSize":$nar_size,"closureInfo":"${closure}"}
        JSON
      '';
  # Evaluates from a committed plan to the program's derivation, without solving
  # and without building the program.
  mkLockCacheManifest =
    name: planFile: root:
    let
      manifest = builtins.toJSON {
        schema = "penance/lock-cache-manifest/1";
        planHash = builtins.hashFile "sha256" planFile;
        rootDrv = builtins.unsafeDiscardStringContext root.drvPath;
      };
    in
    pkgs.runCommandLocal name { } ''
      printf '%s\n' ${pkgs.lib.escapeShellArg manifest} > "$out"
    '';
  penanceMscBundle = mkMscBundle "penance-msc-bundle" penanceBenchViaLock;
  haskellNixMscBundle = mkMscBundle "haskell-nix-msc-bundle" haskellNixBenchExe;
  penanceLockCacheManifest = mkLockCacheManifest "penance-cache-manifest" (
    benchSrc + "/penance.lock"
  ) penanceBenchViaLock;
  haskellNixMaterializedManifest = mkLockCacheManifest "haskell-nix-cache-manifest" (
    haskellNixBenchMaterializedPlan + "/.plan.nix/penance-bench.nix"
  ) haskellNixBenchMaterializedExe;
  penanceProjectVariants = mkVariantBundle "penance-project-variants" [
    {
      name = "baseline";
      path = penanceBenchViaLock;
    }
    {
      name = "ghcOptions-O1";
      path = penanceBenchO1ViaLock;
    }
  ];
  haskellNixProjectVariants = mkVariantBundle "haskell-nix-project-variants" [
    {
      name = "baseline";
      path = haskellNixBenchExe;
    }
    {
      name = "ghcOptions-O1";
      path = haskellNixBenchO1Exe;
    }
  ];
  mkWarpLoop =
    name: root:
    let
      closure = pkgs.closureInfo { rootPaths = [ root ]; };
    in
    pkgs.runCommand name
      {
        nativeBuildInputs = [
          pkgs.coreutils
        ];
      }
      ''
        ${copyClosureCache closure "$out/device-cache"}
        mkdir -p "$out/run/services/penance-bench"
        ln -s ${root}/bin/penance-bench "$out/run/services/penance-bench/current"
        test -x "$out/run/services/penance-bench/current"
        path_count="$(wc -l < "$out/device-cache/store-paths" | tr -d ' ')"
        service_nar_size="$(cat "$out/device-cache/total-nar-size")"
        cat > "$out/status.json" <<JSON
        {"schema":"penance/warp-loop/1","service":"penance-bench","root":"${root}","mode":"test","hotSwap":"$out/run/services/penance-bench/current","pathCount":$path_count,"narSize":$service_nar_size,"closureInfo":"${closure}"}
        JSON
      '';
  penanceWarpLoop = mkWarpLoop "penance-warp-loop" penanceBenchViaLock;
  haskellNixWarpBaseline = mkWarpLoop "haskell-nix-warp-baseline" haskellNixBenchExe;
in
{
  inherit
    copyClosureCache
    mkMscBundle
    mkLockCacheManifest
    penanceMscBundle
    haskellNixMscBundle
    penanceLockCacheManifest
    haskellNixMaterializedManifest
    penanceProjectVariants
    haskellNixProjectVariants
    mkWarpLoop
    penanceWarpLoop
    haskellNixWarpBaseline
    ;
}
