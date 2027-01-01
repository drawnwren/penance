# Module-granular program builds: a recursive-Nix planner runs `ghc -M`, emits
# one content-addressed derivation per module, and the program is the output of
# the final assemble derivation.
{
  lib,
  pkgs,
  componentBinName,
  componentContext,
  componentDependencyNames,
  ifaceCanonicalizerFor,
  linkersFor,
  modulePath,
  packageFiles,
  penancePlanner,
  runtimeWrapperArgsFor,
  ...
}:

{
  hpkgs,
  srcPath,
  lock,
  ghcOptions,
  runExecutables,
  pkg,
  component,
  externalContext,
  # Component builds of the project. Libraries this program does not compile
  # itself come from here.
  packageBuilds,
  dependencyOptions,
}:
let
  ownLibrary = lib.findFirst (candidate: candidate.name == "lib") null pkg.components;
  usesMixins = item: item.holes != [ ] || item.instantiations != [ ] || item.mixins != [ ];

  # The package's own library is compiled along with the program, one derivation
  # per module, if one list of flags fits both and it needs nothing but Haskell.
  # A field that is not in one of these lists keeps them apart.
  separateFields = [
    "name"
    "unitId"
    "kind"
    "main"
    "signatures"
    "needsFullDb"
    "spliceDepends"
  ];
  mergedFields = [
    "dependencies"
    "extraFiles"
    "externalDepends"
    "externalExeDepends"
    "generated"
    "modules"
    "sourceDirs"
  ];
  sharedFields = [
    "ccOptions"
    "cppOptions"
    "defaultExtensions"
    "defaultLanguage"
    "ghcOptions"
    "hsc2hsOptions"
    "includeDirs"
    "includes"
    "installIncludes"
  ];
  compilesLibrary =
    ownLibrary != null
    && !(pkg ? setup)
    && builtins.elem pkg.name (componentDependencyNames component)
    && !(usesMixins ownLibrary)
    && !(usesMixins component)
    && lib.all (field: ownLibrary.${field} == component.${field}) sharedFields
    && lib.all (
      field:
      ownLibrary.${field} == [ ] || builtins.elem field (separateFields ++ mergedFields ++ sharedFields)
    ) (builtins.attrNames ownLibrary);
  # The program with that library as one component.
  merged =
    component
    // lib.optionalAttrs compilesLibrary (
      lib.genAttrs mergedFields (field: lib.unique (ownLibrary.${field} ++ component.${field}))
      // {
        dependencies = builtins.filter (
          dependency: componentDependencyNames { dependencies = [ dependency ]; } != [ pkg.name ]
        ) (lib.unique (ownLibrary.dependencies ++ component.dependencies));
      }
    );
  context = componentContext {
    inherit
      hpkgs
      srcPath
      pkg
      packageBuilds
      externalContext
      dependencyOptions
      ghcOptions
      ;
    component = merged;
  };
  # Modules without splices see only interfaces of other libraries.
  ifaceValues = context.flagValues { localDbAttr = "dbIface"; };
  fullValues = context.flagValues { localDbAttr = "dbFull"; };
  packageInputs =
    values:
    map (unitId: externalContext.slices.${unitId}) values.closureHackageUnitIds
    ++ values.localDbs
    ++ map lib.getDev context.buildInputs
    ++ map lib.getBin context.nativeBuildInputs
    ++ context.settings;

  # Runs in a derivation of its own, with the modules that have a `foreign export`
  # in `stubs`.
  foreignScript = pkgs.writeText "penance-${context.name}-foreign.sh" ''
    ${context.enterSource context.otherFiles}
    ${context.setFlags ifaceValues}
    for module in $stubs; do
      (cd "$module" && find . -name '*_stub.h' -exec cp --parents -t "$OLDPWD/../build" {} +)
    done
    ${context.compileForeign}
    cp -R ../foreign-build "$out"
  '';
  # What a splice, `#include` or `capi` import may read.
  moduleFiles = context.withSetup (packageFiles {
    inherit srcPath pkg;
    name = "files";
    components = [ merged ];
    modules = false;
  });
  binName = componentBinName component;
  runtimeWrapperArgs = runtimeWrapperArgsFor dependencyOptions;
  name = "penance-${context.name}-dyndrv";

  toolDrvs = [
    pkgs.bash
    hpkgs.ghc
    pkgs.coreutils
    pkgs.findutils
    pkgs.gnugrep
    pkgs.gnused
    (ifaceCanonicalizerFor lock.compiler)
  ];
  settingsFile = pkgs.writeText "${name}-settings.json" (
    builtins.toJSON {
      inherit (pkgs.stdenv.hostPlatform) system;
      nix = "${pkgs.nix}/bin/nix";
      bash = "${pkgs.bash}/bin/bash";
      path = lib.makeBinPath (toolDrvs ++ context.nativeBuildInputs);
      program = binName;
      runProgram = runExecutables && runtimeWrapperArgs == [ ];
      tools = map (tool: builtins.unsafeDiscardStringContext tool.drvPath) toolDrvs;
      ifaceInputs = packageInputs ifaceValues;
      fullInputs = packageInputs fullValues;
      libraryPath = lib.concatStringsSep ":" fullValues.localDynamicLibraryDirs;
      files = moduleFiles;
      foreignScript = if context.hasForeignSources then foreignScript else null;
      linkInputs =
        linkersFor hpkgs.ghc
        ++ lib.optional (context.extraLibDirs ++ context.extraFrameworkDirs != [ ]) context.otherFiles
        ++ map lib.getLib context.buildInputs;
    }
  );
  recursiveNixConfig = pkgs.writeTextDir "nix.conf" ''
    experimental-features = nix-command flakes ca-derivations dynamic-derivations recursive-nix
  '';
  plannerInputs = [
    hpkgs.ghc
    penancePlanner
    pkgs.coreutils
    pkgs.findutils
    pkgs.gnugrep
    pkgs.gnused
    pkgs.nix
  ]
  ++ context.nativeBuildInputs;

  # Defines `emit_root WORK OUT`, which plans the program in directory WORK and
  # writes the root derivation to OUT.
  emitRoot = ''
    emit_root() (
      mkdir -p "$1"
      cd "$1"
      ${context.enterSource context.projectedSource}
      ${context.setSourceDirs}
      ${context.setFlags fullValues}
      printf '%s\n' "''${ghc_flags[@]}" > ../full-ghc-flags.txt
      ${context.setFlags ifaceValues}
      printf '%s\n' "''${ghc_flags[@]}" > ../ghc-flags.txt
      ${context.setLinkFlags}
      printf '%s\n' "''${link_flags[@]}" > ../link-flags.txt
      find_sources ${lib.escapeShellArgs (map modulePath merged.modules)}
      # To find imports it need not load the plugins, whose code it cannot see here.
      ghc -M "''${ghc_flags[@]}" "''${source_dirs[@]/#/-i}" -fclear-plugins -dep-suffix "" -include-pkg-deps \
        -outputdir ../build -dep-makefile ../module-deps.mk "''${found_sources[@]}"
      penance-plan emit-modules --settings ${settingsFile} --work "$1" --out "$2"
    )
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
  program =
    pkgs.runCommand name
      { nativeBuildInputs = lib.optional (runtimeWrapperArgs != [ ]) pkgs.makeWrapper; }
      ''
        mkdir -p "$out"
        cp -R ${builtins.outputOf (builtins.unsafeDiscardOutputDependency planner.outPath) "out"}/. "$out/"
        ${lib.optionalString (runtimeWrapperArgs != [ ]) ''
          chmod -R u+w "$out"
          wrapProgram "$out/bin/${binName}" ${lib.escapeShellArgs runtimeWrapperArgs}
          ${lib.optionalString runExecutables ''"$out/bin/${binName}" > "$out/output.txt"''}
        ''}
      '';
in
program
// {
  inherit
    planner
    mkPlanner
    emitRoot
    plannerInputs
    recursiveNixConfig
    ;
}
