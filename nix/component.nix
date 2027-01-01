# A component as all its builders see it: its files, and its settings as flags.
# No other file decides how a field of the `.cabal` file reaches a tool, so a
# library, a program and each module of a program get the same.
{
  lib,
  pkgs,
  componentFlagValues,
  contentAddressedAttrs,
  generatedSourceDirs,
  linkerFlags,
  packageFiles,
  packageSetup,
  sanitizeName,
  shellArrayLines,
  ...
}:

{
  hpkgs,
  srcPath,
  pkg,
  component,
  packageBuilds,
  externalContext,
  dependencyOptions,
  ghcOptions,
}:
let
  name = "${sanitizeName pkg.name}-${sanitizeName component.name}";
  inherit (dependencyOptions) nativeBuildInputs;
  # Module mode has no standard environment, which would bring the propagated ones.
  buildInputs = lib.closePropagation dependencyOptions.buildInputs;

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
  # A setup script asks `pkg-config` itself.
  pkgconfig =
    if component.pkgconfigDepends == [ ] || setup != null then
      null
    else
      pkgs.runCommand "penance-${name}-pkg-config"
        (
          {
            inherit nativeBuildInputs;
            inherit (dependencyOptions) buildInputs;
          }
          // contentAddressedAttrs
        )
        ''
          ask() {
            pkg-config "$1" ${lib.escapeShellArgs component.pkgconfigDepends} || {
              echo ${lib.escapeShellArg "penanceProject: `${pkg.name}:${component.name}` needs these for `pkgconfig-depends`; add the packages that have them to `buildInputs`"} >&2
              exit 1
            }
          }
          mkdir -p "$out/flags"
          cd "$out/flags"
          settings=${lib.escapeShellArg (sanitizeName component.name)}
          touch "$settings".{${lib.concatStringsSep "," settingsFiles}}
          compile="$(ask --cflags)"
          link="$(ask --libs)"
          # Cabal sorts them in the same way.
          for word in $compile; do
            case "$word" in
              -I*) printf '%s\n' "''${word#-I}" >> "$settings.include-dirs" ;;
              *) printf '%s\n' "-optc$word" >> "$settings.foreign" ;;
            esac
          done
          for word in $link; do
            case "$word" in
              -l*) printf '%s\n' "''${word#-l}" >> "$settings.extra-libraries" ;;
              -L*) printf '%s\n' "''${word#-L}" >> "$settings.library-dirs" ;;
              *) printf '%s\n' "$word" >> "$settings.ld-options" ;;
            esac
          done
        '';
  # What `tools/SetupInfo.hs` writes too: one setting on each line.
  settingsFiles = [
    "include-dirs"
    "ghc-options"
    "haskell"
    "foreign"
    "foreign-sources"
    "cmm"
    "extra-libraries"
    "library-dirs"
    "ld-options"
  ];
  # Derivations with settings that the lock does not have.
  settings = lib.optional (setup != null) setup ++ lib.optional (pkgconfig != null) pkgconfig;
  settingsFile =
    kind: directory:
    assert builtins.elem kind settingsFiles;
    "${directory}/flags/${sanitizeName component.name}.${kind}";
  append =
    array: kind: prefix:
    lib.concatMapStrings (directory: ''
      append_lines ${array} ${settingsFile kind directory} ${lib.escapeShellArg prefix}
    '') settings;

  # Adds the files that the setup script made to some of the package's.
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
  # Everything but modules. What uses this does not change with them.
  otherFiles = withSetup (packageFiles {
    inherit srcPath pkg;
    name = "files";
    components = [ (component // { sourceDirs = [ ]; }) ];
    modules = false;
  });
  projectedSource = packageFiles {
    inherit srcPath pkg;
    inherit (component) name;
    components = [ component ];
  };
  inOtherFiles =
    directory: if lib.hasPrefix "/" directory then directory else "${otherFiles}/${directory}";
  sourceDirs = component.sourceDirs ++ generatedSourceDirs context;

  option = prefix: field: map (value: "${prefix}${value}") (component.${field} or [ ]);

  context = {
    inherit
      name
      hpkgs
      srcPath
      pkg
      component
      externalContext
      packageBuilds
      dependencyOptions
      ghcOptions
      buildInputs
      nativeBuildInputs
      setup
      settings
      withSetup
      otherFiles
      projectedSource
      sourceDirs
      ;

    # Package flags with interfaces or also the code of local libraries.
    flagValues =
      {
        localDbAttr,
        # Packages whose code splices run, or null for all.
        spliceDepends ? null,
      }:
      componentFlagValues {
        inherit
          externalContext
          pkg
          component
          packageBuilds
          localDbAttr
          spliceDepends
          ;
      };
    # For a whole component at once.
    localDependencyDb = if component.needsFullDb then "dbFull" else "dbIface";
    compileValues = context.flagValues {
      localDbAttr = context.localDependencyDb;
      inherit (component) spliceDepends;
    };

    # Goes to a copy of `files`, one of the above.
    enterSource = files: ''
      . ${./tools/component.sh}
      mkdir build foreign-build
      cp -R ${files} source
      chmod -R u+w source
      ${lib.optionalString (setup != null) "cp -R ${setup}/source/. source && chmod -R u+w source"}
      cd source
    '';

    # For `find_sources`, and GHC's `-i`.
    setSourceDirs = ''
      source_dirs=(
      ${shellArrayLines sourceDirs}
      )
    '';

    # Sets `common_flags` for any source, and `ghc_flags` for modules.
    setFlags = values: ''
      package_flags=(
      ${shellArrayLines values.flags}
      )
      ${values.packageFlagsShell}
      common_flags=(
        "''${package_flags[@]}"
      ${shellArrayLines (
        option "-I" "includeDirs"
        ++ map (input: "-I${lib.getDev input}/include") buildInputs
        ++ stdDevGhcOptions
        ++ component.ghcOptions
      )}
      )
      ${append "common_flags" "include-dirs" "-I"}
      ${append "common_flags" "ghc-options" ""}
      common_flags+=(
      ${shellArrayLines ghcOptions}
      )
      cpp_flags=(
      ${shellArrayLines (option "-optP" "cppOptions")}
      )
      # Options come after extensions, which they can change.
      ghc_flags=(
      ${shellArrayLines (
        lib.optional (component ? defaultLanguage) "-X${component.defaultLanguage}"
        ++ option "-X" "defaultExtensions"
      )}
        "''${cpp_flags[@]}"
      ${shellArrayLines (
        lib.concatMap (header: [
          "-#include"
          header
        ]) component.includes
      )}
      )
      ${append "ghc_flags" "haskell" ""}
      ghc_flags+=("''${common_flags[@]}")
    '';
    # For splices, which load the libraries.
    setLibraryPath = values: ''
      dynamic_library_path=${lib.escapeShellArg (lib.concatStringsSep ":" values.localDynamicLibraryDirs)}
      export DYLD_LIBRARY_PATH="$dynamic_library_path''${DYLD_LIBRARY_PATH:+:$DYLD_LIBRARY_PATH}"
      export LD_LIBRARY_PATH="$dynamic_library_path''${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
    '';

    setForeignFlags = ''
      foreign_sources=(
      ${shellArrayLines component.foreignSources}
      )
      ${append "foreign_sources" "foreign-sources" ""}
      foreign_flags=(
      ${shellArrayLines (
        option "-optc" "ccOptions" ++ option "-optcxx" "cxxOptions" ++ option "-opta" "asmOptions"
      )}
      )
      ${append "foreign_flags" "foreign" ""}
      cmm_flags=(
        "''${cpp_flags[@]}"
      ${shellArrayLines component.cmmOptions}
      )
      ${append "cmm_flags" "cmm" ""}
    '';
    hasForeignSources = component.foreignSources != [ ] || setup != null;
    compileForeign = lib.optionalString context.hasForeignSources ''
      ${context.setForeignFlags}
      compile_foreign
    '';

    # The linker comes first: the last `-fuse-ld` counts, so a project can choose
    # another.
    setLinkFlags = ''
      link_flags=(
      ${shellArrayLines (
        linkerFlags hpkgs.ghc
        ++ map (directory: "-L${directory}") context.extraLibDirs
        ++ option "-l" "extraLibs"
        ++ option "-optl" "ldOptions"
        ++ lib.concatMap (directory: [
          "-framework-path"
          directory
        ]) context.extraFrameworkDirs
        ++ lib.concatMap (framework: [
          "-framework"
          framework
        ]) component.frameworks
      )}
      )
      ${append "link_flags" "library-dirs" "-L"}
      ${append "link_flags" "extra-libraries" "-l"}
      ${append "link_flags" "ld-options" "-optl"}
      link_flags+=(
      ${shellArrayLines (
        lib.concatMap (input: [
          "-L${lib.getLib input}/lib"
          "-optl-Wl,-rpath,${lib.getLib input}/lib"
        ]) buildInputs
      )}
      )
    '';

    # For users of a library.
    includeDirs = map inOtherFiles component.includeDirs;
    extraLibDirs = map inOtherFiles component.extraLibDirs;
    extraFrameworkDirs = map inOtherFiles component.extraFrameworkDirs;
    # Shell words from the settings that the lock does not have. Only absolute
    # paths mean anything to users.
    settingsWords =
      kind:
      lib.concatMapStrings (
        directory:
        " $(grep ${
           if lib.hasSuffix "-dirs" kind then "^/" else "."
         } ${settingsFile kind directory} | tr '\\n' ' ')"
      ) settings;
  };

  stdDevGhcOptions = [
    "-O0"
    "-fomit-interface-pragmas"
    "-fignore-interface-pragmas"
    "-fhide-source-paths"
    "-fdiagnostics-color=never"
  ];
in
lib.throwIf (component.unsupported != [ ]) "penanceProject: `${pkg.name}:${component.name}` uses ${
  lib.concatMapStringsSep " and " (field: "`${field}`") component.unsupported
}, which Penance does not support" context
