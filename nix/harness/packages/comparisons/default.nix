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
in
{
  packages = {
    inherit
      haskellNixMaterializedManifest
      haskellNixProjectVariants
      penanceLockCacheManifest
      penanceProjectVariants
      ;
  };
  scope = { };
}
