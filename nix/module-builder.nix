# Module-granular program builds: a recursive-Nix planner runs `ghc -M`, emits
# one content-addressed derivation per module, and the program is the output of
# the final assemble derivation.
{
  lib,
  pkgs,
  penancePlanner,
  ifaceCanonicalizer,
  stdDevGhcOptions,
  sanitizeName,
  shellArrayLines,
}:

{
  hpkgs,
  srcPath,
  lock,
  ghcOptions,
  runExecutables,
  pkg,
  component,
}:
let
  label = "${pkg.name}:${component.name}";
  unsupported = reason: throw "penanceProject: module mode cannot build `${label}`: ${reason}";
  unitsById = builtins.listToAttrs (
    map (unit: {
      name = unit.unitId;
      value = unit;
    }) (lock.externalUnits or [ ])
  );
  dependencyName = dependency: builtins.head (lib.splitString " " dependency);
  dependsOnLibrary = builtins.elem pkg.name (map dependencyName (component.dependencies or [ ]));
  libraries = builtins.filter (candidate: candidate.name == "lib") pkg.components;
  components = lib.optionals dependsOnLibrary libraries ++ [ component ];
  otherLocal = builtins.filter (
    name: name != pkg.name && builtins.any (candidate: candidate.name == name) lock.packages
  ) (lib.concatMap (item: map dependencyName (item.dependencies or [ ])) components);
  sublibraries = builtins.filter (lib.hasPrefix "${pkg.name}:") (
    lib.concatMap (item: map dependencyName (item.dependencies or [ ])) components
  );
  directUnits = map (unitId: unitsById.${unitId}) (
    lib.unique (lib.concatMap (item: item.externalDepends or [ ]) components)
  );
  hackageUnits = builtins.filter (unit: unit.source != "ghc-boot") directUnits;
  foreign = builtins.any (item: (item.cSources or [ ]) != [ ]) components;
  languages = lib.unique (map (item: item.defaultLanguage or null) components);
  # One flag list covers every module, so settings must agree across components.
  uniform =
    field:
    lib.length (lib.unique (map (item: lib.sort lib.lessThan (item.${field} or [ ])) components)) == 1;
  supported =
    if otherLocal != [ ] then
      unsupported "it depends on local package `${builtins.head otherLocal}`"
    else if hackageUnits != [ ] then
      unsupported "it depends on Hackage package `${(builtins.head hackageUnits).name}`"
    else if foreign then
      unsupported "C sources are not supported"
    else if
      builtins.any (item: item ? instantiations || (item.signatures or [ ]) != [ ]) components
    then
      unsupported "Backpack is not supported"
    else if sublibraries != [ ] then
      unsupported "it depends on sublibrary `${builtins.head sublibraries}`"
    else if pkg.path != "." then
      unsupported "its package is not at the project root"
    else if
      lib.length languages != 1
      || !(uniform "defaultExtensions")
      || !(uniform "ghcOptions")
      || !(uniform "cppOptions")
    then
      unsupported "its library and program use different compiler settings"
    else
      true;

  packageFlags = lib.concatMap (name: [
    "-package"
    name
  ]) (lib.unique ([ "base" ] ++ map (unit: unit.name) directUnits));
  ghcFlags = [
    "-hide-all-packages"
    "-no-user-package-db"
  ]
  ++ packageFlags
  ++ lib.optional (builtins.head languages != null) "-X${builtins.head languages}"
  ++ map (extension: "-X${extension}") (component.defaultExtensions or [ ])
  ++ stdDevGhcOptions
  ++ map (option: "-optP${option}") (component.cppOptions or [ ])
  ++ (component.ghcOptions or [ ])
  ++ ghcOptions;
  sourceDirs = lib.unique (lib.concatMap (item: item.sourceDirs or [ "." ]) components);
  rootModules = lib.concatMap (item: item.modules or [ ]) components;
  binName = lib.last (lib.splitString ":" component.name);
  name = "penance-${sanitizeName pkg.name}-${sanitizeName component.name}-dyndrv";

  toolDrvs = [
    pkgs.bash
    hpkgs.ghc
    pkgs.coreutils
    pkgs.findutils
    pkgs.gnugrep
    ifaceCanonicalizer
  ];
  recursiveNixConfig = pkgs.writeTextDir "nix.conf" ''
    experimental-features = nix-command flakes ca-derivations dynamic-derivations recursive-nix
  '';
  plannerInputs = [
    hpkgs.ghc
    penancePlanner
    pkgs.coreutils
    pkgs.findutils
    pkgs.nix
  ];

  # Defines `emit_root WORK OUT`, which plans the program in directory WORK and
  # writes the root derivation to OUT. WORK/module-plan.json holds the plan.
  emitRoot = ''
    emit_root() {
      local work="$1" root_out="$2"
      mkdir -p "$work/make-build"
      cp -R ${srcPath} "$work/source"
      chmod -R u+w "$work/source"
      cp ${pkgs.writeText "penance-lowered-lock.json" (builtins.toJSON lock)} "$work/penance.lock"
      (
        cd "$work/source"
        source_dirs=(
    ${shellArrayLines sourceDirs}
        )
        root_modules=(
    ${shellArrayLines rootModules}
        )
        ghc_flags=(
    ${shellArrayLines ghcFlags}
        )
        dep_flags=("''${ghc_flags[@]}" -dep-suffix "" -include-pkg-deps -odir "$work/make-build" -hidir "$work/make-build")
        for source_dir in "''${source_dirs[@]}"; do
          dep_flags+=("-i$source_dir")
        done
        make_sources=()
        for module in "''${root_modules[@]}"; do
          case "$module" in
            *.hs | *.lhs) candidates=("$module") ;;
            *) candidates=("''${module//.//}.hs" "''${module//.//}.lhs") ;;
          esac
          found=""
          for source_dir in "''${source_dirs[@]}"; do
            for candidate in "''${candidates[@]}"; do
              if [ -z "$found" ] && [ -f "$source_dir/$candidate" ]; then
                found="$source_dir/$candidate"
              fi
            done
          done
          if [ -z "$found" ]; then
            echo "penanceProject: no source found for module $module" >&2
            exit 1
          fi
          make_sources+=("$found")
        done
        ghc -M "''${dep_flags[@]}" -dep-makefile "$work/module-deps.mk" "''${make_sources[@]}"
        penance-plan module-plan \
          --makefile "$work/module-deps.mk" \
          --lock "$work/penance.lock" \
          --component ${lib.escapeShellArg component.name} \
          --out "$work/module-plan.json"
        printf '%s\n' "''${ghc_flags[@]}" > "$work/ghc-flags.txt"
        penance-plan emit-bench-dyndrv \
          --module-plan "$work/module-plan.json" \
          --src-root "$PWD" \
          --out "$root_out" \
          --system ${lib.escapeShellArg pkgs.stdenv.hostPlatform.system} \
          --nix-bin ${pkgs.nix}/bin/nix \
          --builder ${lib.escapeShellArg "${pkgs.bash}/bin/bash"} \
          --path ${lib.escapeShellArg (lib.makeBinPath toolDrvs)} \
          --ghc-flags "$work/ghc-flags.txt" \
          --bin-name ${lib.escapeShellArg binName} \
          ${lib.optionalString runExecutables "--run-program"} \
          ${lib.concatMapStringsSep " " (
            tool: "--tool-drv ${lib.escapeShellArg (builtins.unsafeDiscardStringContext tool.drvPath)}"
          ) toolDrvs}
      )
    }
  '';
  mkPlanner =
    plannerName:
    pkgs.runCommand plannerName
      {
        __contentAddressed = true;
        outputHashMode = "text";
        outputHashAlgo = "sha256";
        requiredSystemFeatures = [ "recursive-nix" ];
        NIX_CONF_DIR = recursiveNixConfig;
        nativeBuildInputs = plannerInputs;
      }
      ''
        set -euo pipefail
        ${emitRoot}
        emit_root "$TMPDIR/plan" "$TMPDIR/root.drv"
        cp "$TMPDIR/root.drv" "$out"
      '';
  planner = mkPlanner "${name}-planner.drv";
in
assert supported;
(pkgs.runCommand name { } ''
  mkdir -p "$out"
  cp -R ${builtins.outputOf (builtins.unsafeDiscardOutputDependency planner.outPath) "out"}/. "$out/"
'')
// {
  inherit
    planner
    mkPlanner
    emitRoot
    plannerInputs
    recursiveNixConfig
    ;
}
