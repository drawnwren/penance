# Module-granular program builds: a recursive-Nix planner runs `ghc -M`, emits
# one content-addressed derivation per module, and the program is the output of
# the final assemble derivation.
{
  lib,
  pkgs,
  penancePlanner,
  ifaceCanonicalizerFor,
  stdDevGhcOptions,
  sanitizeName,
  shellArrayLines,
  componentFlagValues,
  componentExtensionFlags,
  componentCabalGhcOptions,
  componentDependencyNames,
  componentHaskellForeignFlags,
  componentHoles,
  componentOtherFiles,
  componentSourceProjection,
  componentCCompileFlags,
  componentLinkFlags,
  contentAddressedAttrs,
  packageSetup,
  runtimeWrapperArgsFor,
  generatedSourceDirs,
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
  componentBuilds = packageBuilds.${pkg.name}.components;
  ownLibrary = lib.findFirst (candidate: candidate.name == "lib") null pkg.components;
  present = value: value != null && value != [ ];
  usesMixins =
    item:
    componentHoles item != [ ]
    || present (item.instantiations or null)
    || present (item.mixins or null);

  # The package's own library is compiled along with the program, one derivation
  # per module, if one list of flags fits both and it needs nothing but Haskell.
  agree =
    field:
    lib.sort lib.lessThan (ownLibrary.${field} or [ ])
    == lib.sort lib.lessThan (component.${field} or [ ]);
  setup = packageSetup {
    inherit
      hpkgs
      externalContext
      srcPath
      pkg
      packageBuilds
      dependencyOptions
      ;
  };
  setupFlags =
    extension:
    lib.optional (setup != null) "@${setup}/flags/${sanitizeName component.name}.${extension}";
  # A directory of the package's files, with those its setup script made.
  withSetup =
    files:
    if setup == null then
      files
    else
      pkgs.runCommand "penance-${sanitizeName pkg.name}-files" contentAddressedAttrs ''
        cp -R ${files} "$out"
        chmod -R u+w "$out"
        cp -R ${setup}/source/. "$out"
      '';
  compilesLibrary =
    ownLibrary != null
    && setup == null
    && builtins.elem pkg.name (componentDependencyNames component)
    && !(usesMixins ownLibrary)
    && !(usesMixins component)
    && !(builtins.any (field: present (ownLibrary.${field} or null)) [
      "cSources"
      "ldOptions"
      "extraLibs"
      "extraLibDirs"
      "frameworks"
      "extraFrameworkDirs"
    ])
    && ownLibrary.defaultLanguage or null == component.defaultLanguage or null
    && agree "defaultExtensions"
    && agree "ghcOptions"
    && agree "cppOptions"
    && agree "includeDirs"
    && agree "includes";
  components = lib.optional compilesLibrary ownLibrary ++ [ component ];
  # Everything the compiled modules may import from other libraries.
  imports = component // {
    dependencies = builtins.filter (
      dependency:
      !(compilesLibrary && componentDependencyNames { dependencies = [ dependency ]; } == [ pkg.name ])
    ) (lib.unique (lib.concatMap (item: item.dependencies or [ ]) components));
    externalDepends = lib.unique (lib.concatMap (item: item.externalDepends or [ ]) components);
  };
  flagValuesFor =
    localDbAttr:
    componentFlagValues {
      inherit
        externalContext
        pkg
        componentBuilds
        packageBuilds
        localDbAttr
        ;
      component = imports;
    };
  # Modules without splices see only interfaces of other libraries.
  ifaceValues = flagValuesFor "dbIface";
  fullValues = flagValuesFor "dbFull";
  packageInputs =
    values:
    map (unitId: externalContext.slices.${unitId}) values.closureHackageUnitIds
    ++ values.localDbs
    ++ map lib.getDev buildInputs
    ++ map lib.getBin nativeBuildInputs
    ++ lib.optional (setup != null) setup;
  ghcFlags =
    values:
    values.flags
    ++ componentExtensionFlags component
    ++ componentHaskellForeignFlags component
    ++ map (input: "-I${lib.getDev input}/include") buildInputs
    ++ stdDevGhcOptions
    ++ componentCabalGhcOptions component
    ++ setupFlags "ghc"
    ++ ghcOptions;
  inputArguments =
    option: values: lib.concatMapStringsSep " " (input: "${option} ${input}") (packageInputs values);
  packageRoot = if pkg.path == "." then srcPath else srcPath + "/${pkg.path}";
  sourceDirs =
    lib.unique (lib.concatMap (item: item.sourceDirs or [ "." ]) components)
    ++ lib.concatMap (
      item:
      generatedSourceDirs {
        inherit
          hpkgs
          externalContext
          srcPath
          pkg
          setup
          ;
        component = item;
        inherit (dependencyOptions) buildInputs;
      }
    ) components;
  # Modules are not compiled in a standard environment, which would bring these.
  buildInputs = lib.closePropagation dependencyOptions.buildInputs;
  inherit (dependencyOptions) nativeBuildInputs;

  # Only for the last step.
  foreignSource = withSetup (
    componentSourceProjection srcPath pkg (component // { sourceDirs = [ ]; })
  );
  cObjects =
    pkgs.runCommand "penance-${sanitizeName pkg.name}-${sanitizeName component.name}-c-objects"
      (
        {
          nativeBuildInputs = [ hpkgs.ghc ] ++ nativeBuildInputs;
          inherit (dependencyOptions) buildInputs;
        }
        // contentAddressedAttrs
      )
      ''
        mkdir "$out"
        cd ${foreignSource}
        c_flags=(
        ${shellArrayLines (
          componentCCompileFlags component
          ++ map (input: "-optc-I${lib.getDev input}/include") buildInputs
          ++ setupFlags "cc"
        )}
        )
        ${lib.concatStrings (
          lib.imap0 (index: source: ''
            ghc -c "''${c_flags[@]}" ${lib.escapeShellArg source} -o "$out/${toString index}.o"
          '') (component.cSources or [ ])
        )}
        ${lib.optionalString (setup != null) ''
          : > "$out/extra"
          index=0
          while IFS= read -r c_source; do
            ghc -c "''${c_flags[@]}" "$c_source" -o "$out/setup-$index.o"
            printf '"%s"\n' "$out/setup-$index.o" >> "$out/extra"
            index=$((index + 1))
          done < ${setup}/flags/${sanitizeName component.name}.c-sources
        ''}
      '';
  hasCSources = present (component.cSources or null) || setup != null;
  linkFlags =
    lib.imap0 (index: _: "${cObjects}/${toString index}.o") (component.cSources or [ ])
    ++ lib.optional (setup != null) "@${cObjects}/extra"
    ++ componentLinkFlags foreignSource component
    ++ setupFlags "ld"
    ++ lib.concatMap (input: [
      "-L${lib.getLib input}/lib"
      "-optl-Wl,-rpath,${lib.getLib input}/lib"
    ]) buildInputs;
  linkInputs =
    lib.optional hasCSources cObjects
    ++ lib.optional (setup != null) setup
    ++ lib.optional (componentLinkFlags foreignSource component != [ ]) foreignSource
    ++ map lib.getLib buildInputs;
  runtimeWrapperArgs = runtimeWrapperArgsFor dependencyOptions;

  # What a splice, `#include` or `capi` import may read.
  otherFiles = withSetup (componentOtherFiles srcPath pkg components);
  rootModules = lib.concatMap (item: item.modules or [ ]) components;
  binName = lib.last (lib.splitString ":" component.name);
  name = "penance-${sanitizeName pkg.name}-${sanitizeName component.name}-dyndrv";

  toolDrvs = [
    pkgs.bash
    hpkgs.ghc
    pkgs.coreutils
    pkgs.findutils
    pkgs.gnugrep
    (ifaceCanonicalizerFor lock.compiler)
  ];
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
  ++ nativeBuildInputs;

  # Defines `emit_root WORK OUT`, which plans the program in directory WORK and
  # writes the root derivation to OUT. WORK/module-plan.json holds the plan.
  emitRoot = ''
    emit_root() {
      local work="$1" root_out="$2"
      mkdir -p "$work/make-build"
      cp -R ${packageRoot} "$work/source"
      chmod -R u+w "$work/source"
      ${lib.optionalString (
        setup != null
      ) ''cp -R ${setup}/source/. "$work/source" && chmod -R u+w "$work/source"''}
      cp ${
        pkgs.writeText "penance-lowered-lock.json" (builtins.toJSON (lock // { packages = [ pkg ]; }))
      } "$work/penance.lock"
      (
        cd "$work/source"
        source_dirs=(
    ${shellArrayLines sourceDirs}
        )
        root_modules=(
    ${shellArrayLines rootModules}
        )
        package_flags=()
        ${ifaceValues.packageFlagsShell}
        ghc_flags=(
    ${shellArrayLines (ghcFlags ifaceValues)}
          "''${package_flags[@]}"
        )
        full_ghc_flags=(
    ${shellArrayLines (ghcFlags fullValues)}
          "''${package_flags[@]}"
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
        printf '%s\n' "''${full_ghc_flags[@]}" > "$work/full-ghc-flags.txt"
        penance-plan emit-bench-dyndrv \
          --module-plan "$work/module-plan.json" \
          --src-root "$PWD" \
          --out "$root_out" \
          --system ${lib.escapeShellArg pkgs.stdenv.hostPlatform.system} \
          --nix-bin ${pkgs.nix}/bin/nix \
          --builder ${lib.escapeShellArg "${pkgs.bash}/bin/bash"} \
          --path ${lib.escapeShellArg (lib.makeBinPath (toolDrvs ++ nativeBuildInputs))} \
          --ghc-flags "$work/ghc-flags.txt" \
          --full-ghc-flags "$work/full-ghc-flags.txt" \
          --library-path ${lib.escapeShellArg (lib.concatStringsSep ":" fullValues.localDynamicLibraryDirs)} \
          ${inputArguments "--iface-input" ifaceValues} \
          ${inputArguments "--full-input" fullValues} \
          --files ${otherFiles} \
          --link-flags ${pkgs.writeText "link-flags" (lib.concatLines linkFlags)} \
          ${lib.concatMapStringsSep " " (input: "--link-input ${input}") linkInputs} \
          --bin-name ${lib.escapeShellArg binName} \
          ${lib.optionalString (runExecutables && runtimeWrapperArgs == [ ]) "--run-program"} \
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
