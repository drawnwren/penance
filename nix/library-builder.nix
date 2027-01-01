# Builds a library, with its interfaces in an output of their own.
{
  lib,
  pkgs,
  buildLocalLibrary,
  bytecodeSpliceFlags,
  componentContext,
  contentAddressedAttrs,
  explainSplices,
  holeProviderShell,
  ifaceCanonicalizerFor,
  libraryClosure,
  moduleBase,
  modulePath,
  openIncludes,
  packageDbFlags,
  parallelMakeFlags,
  seedObjectsFor,
  shellArrayLines,
  ...
}:

{
  hpkgs,
  srcPath,
  lock,
  ghcOptions,
  pkg,
  component,
  packageBuilds,
  externalContext,
  dependencyOptions,
  # The same component built from an earlier source tree, or null.
  previous ? null,
  # Keep GHC's output for a later build's `previous`.
  keepObjects ? false,
  # Whether other components need the dynamic version; see `dynamicPackages`.
  dynamic ? true,
  ...
}@args:
let
  inherit (component) unitId;
  context = componentContext {
    inherit
      hpkgs
      srcPath
      pkg
      component
      packageBuilds
      externalContext
      dependencyOptions
      ghcOptions
      ;
  };
  # Backpack. A library with signatures is indefinite and is only typechecked;
  # `instantiate` builds it with the holes filled. `component.instantiation` is
  # set on such a build.
  inherit (component) signatures;
  allHoles = component.holes;
  inheritedSignatures = lib.subtractLists signatures allHoles;
  instantiation = component.instantiation or null;
  indefinite = allHoles != [ ] && instantiation == null;
  holes = lib.optionalAttrs (instantiation != null) instantiation.holes;
  holeBuilds = lib.unique (
    lib.concatMap (
      hole:
      if hole ? instantiation then
        [
          (packageBuilds.${hole.instantiation.package}.components.${hole.instantiation.component}.instantiate
            hole.instantiation
          )
        ]
      else
        lib.optional (hole ? package) packageBuilds.${hole.package}.components.${hole.component}
    ) (builtins.attrValues holes)
  );
  # Sets `hole_assignments`, and writes the signatures that only the included
  # libraries have.
  holeAssignmentsShell = lib.optionalString (allHoles != [ ]) (
    ''
      hole_list=()
    ''
    + lib.concatMapStrings (hole: ''
      hole_list+=("${hole}=${
        holeProviderShell { inherit externalContext packageBuilds; } (holes.${hole} or { inherit hole; })
      }")
    '') allHoles
    + ''
      hole_assignments="$(IFS=,; printf '%s' "''${hole_list[*]}")"
      case ",$hole_assignments" in
        *=:*)
          echo "penanceProject: no installed id for an implementation in $hole_assignments" >&2
          exit 1
          ;;
      esac
      ghc_flags+=(
        -this-component-id ${lib.escapeShellArg (component.indefiniteUnitId or unitId)}
        -instantiated-with "$hole_assignments"
      )
    ''
    + lib.concatMapStrings (hole: ''
      mkdir -p "$(dirname ${lib.escapeShellArg "../inherited/${signaturePath hole}"})"
      printf '%s\n' '{-# OPTIONS_GHC -w #-}' '{-# LANGUAGE NoImplicitPrelude #-}' ${lib.escapeShellArg "signature ${hole} where"} \
        > ${lib.escapeShellArg "../inherited/${signaturePath hole}"}
      ghc_flags+=(-i../inherited)
    '') inheritedSignatures
  );
  signaturePath = hole: "${moduleBase hole}.hsig";

  moduleNames = component.modules;
  compileValues = context.compileValues // {
    flags =
      context.compileValues.flags
      ++ packageDbFlags (map (build: build.${context.localDependencyDb}) (libraryClosure holeBuilds))
      # GHC checks each implementation against the indefinite library's signatures.
      ++ lib.optionals (instantiation != null) (
        packageDbFlags packageBuilds.${pkg.name}.components.${component.name}.indefiniteDbs
      );
  };

  directLibraries = compileValues.directLibraries ++ holeBuilds;
  localIfaceConfDirs = map (build: "${build.dbIface}/lib/package.conf.d") (
    libraryClosure directLibraries
  );
  registrationDbFlags =
    lib.concatMap
      (confDir: [
        "--package-db"
        confDir
      ])
      (
        map (
          unitId: "${externalContext.slices.${unitId}}/lib/package.conf.d"
        ) compileValues.closureHackageUnitIds
        ++ localIfaceConfDirs
      );
  binutils = "${pkgs.stdenv.cc.bintools.bintools}/bin";
  dependsShell =
    lib.concatMapStrings (externalUnitId: ''
      dependency_id="$(< ${externalContext.installedIds.${externalUnitId}})"
      depends+=("$dependency_id")
    '') compileValues.directLibraryUnitIds
    + ''
      depends+=(${lib.escapeShellArgs (map (build: build.unitId) directLibraries)})
    '';
  # Registers the library in a package database of its own. `ghc-pkg` checks that
  # the files and dependencies it names exist.
  registerShell = database: fields: ''
    mkdir -p "${database}"
    ghc-pkg ${lib.escapeShellArgs registrationDbFlags} --package-db "${database}" register - <<CONF
    ${lib.concatStringsSep "\n" (
      [
        "name: ${pkg.name}"
        "version: ${pkg.version}"
        "id: ${unitId}"
        "key: ${unitId}"
        "exposed: True"
        "exposed-modules: ${lib.concatStringsSep " " moduleNames}"
      ]
      ++ lib.optional (allHoles != [ ]) "instantiated-with: $hole_assignments"
      ++ fields
    )}
    CONF
  '';
  interfaceFields = [
    "import-dirs: $iface/lib/ghc/${unitId}"
    "include-dirs: ${lib.concatStringsSep " " context.includeDirs}${context.settingsWords "include-dirs"}"
    "includes: ${lib.concatStringsSep " " (component.includes ++ component.installIncludes)}"
    "depends: \${depends[*]}"
  ];
  codeFields =
    let
      libraryDirs = "$out/lib ${lib.concatStringsSep " " context.extraLibDirs}${context.settingsWords "library-dirs"}";
    in
    [
      "library-dirs: ${libraryDirs}"
      "dynamic-library-dirs: ${libraryDirs}"
      "hs-libraries: HS${unitId}"
      "extra-libraries: ${lib.concatStringsSep " " component.extraLibs}${context.settingsWords "extra-libraries"}"
      "extra-ghci-libraries: ${lib.concatStringsSep " " component.extraGhciLibs}"
      "ld-options: ${lib.concatStringsSep " " component.ldOptions}${context.settingsWords "ld-options"}"
      "framework-dirs: ${lib.concatStringsSep " " context.extraFrameworkDirs}"
      "frameworks: ${lib.concatStringsSep " " component.frameworks}"
    ];
  compilerVersion = lib.removePrefix "ghc-" lock.compiler;
  seed = seedObjectsFor {
    inherit context previous;
    flagValues = compileValues;
    modules = moduleNames;
  };
  # Programs on Darwin link shared libraries.
  shared = dynamic || pkgs.stdenv.hostPlatform.isDarwin;
  packageName =
    "penance-${context.name}"
    + lib.optionalString (instantiation != null) "-${lib.last (lib.splitString "+" unitId)}";
  libDrv =
    pkgs.runCommand packageName
      (
        {
          outputs = [
            "out"
            "iface"
          ]
          ++ lib.optional keepObjects "objects";
          nativeBuildInputs = [
            hpkgs.ghc
            (ifaceCanonicalizerFor lock.compiler)
            pkgs.findutils
          ]
          ++ context.nativeBuildInputs;
          inherit (dependencyOptions) buildInputs;
          passthru = { inherit (context) localDependencyDb; };
        }
        // seed.attrs
        // contentAddressedAttrs
      )
      ''
        mkdir -p "$out/lib" "$iface/lib/ghc/${unitId}"
        ${context.enterSource context.projectedSource}
        ${context.setSourceDirs}
        ${context.setFlags compileValues}
        ghc_flags+=(
        ${shellArrayLines (
          [
            "-this-unit-id"
            unitId
          ]
          ++ lib.optionals (!indefinite) (
            if shared then [ "-dynamic-too" ] else bytecodeSpliceFlags component
          )
          ++ [
            "-outputdir"
            "../build"
          ]
        )}
          "''${source_dirs[@]/#/-i}"
        )
        ${holeAssignmentsShell}
        ${context.setLibraryPath compileValues}

        find_sources ${lib.escapeShellArgs (map modulePath (moduleNames ++ signatures))}
        found_sources+=(${
          lib.escapeShellArgs (map (hole: "../inherited/${signaturePath hole}") inheritedSignatures)
        })

        ${lib.optionalString indefinite ''
          ghc --make -no-link -fno-code -fwrite-interface "''${ghc_flags[@]}" "''${found_sources[@]}"
          cp -R ../build "$out/lib/interfaces"
          ${registerShell "$out/lib/package.conf.d" [
            "indefinite: True"
            "signatures: ${lib.concatStringsSep " " signatures}"
            "import-dirs: $out/lib/interfaces"
          ]}
          exit 0
        ''}
        ${seed.script}${explainSplices component ''ghc --make -no-link ${parallelMakeFlags} "''${ghc_flags[@]}" "''${found_sources[@]}"''}
        ${lib.optionalString keepObjects "cp -a ../build \"$objects\""}
        ${context.compileForeign}

        # Dependents stop at an interface that did not change.
                penance-iface-canon --tree "$(cd ../build && pwd)" "$iface/lib/ghc/${unitId}" \
                  --expect-version ${lib.replaceStrings [ "." ] [ "" ] compilerVersion}
        mapfile -t objects < <(find ../build -name '*.o' -type f | sort; find ../foreign-build -name '*.o' -type f | sort)
        ${binutils}/ar rcs "$out/lib/libHS${unitId}.a" "''${objects[@]}"

        ${lib.optionalString shared ''
                  mapfile -t dynamic_objects < <(find ../build -name '*.dyn_o' -type f | sort; find ../foreign-build -name '*.o' -type f | sort)
                  test "''${#dynamic_objects[@]}" -gt 0
                  case "$(uname -s)" in
                    Darwin) shared_suffix=dylib ;;
                    Linux) shared_suffix=so ;;
                    *) echo "penanceProject: unsupported shared-library platform $(uname -s)" >&2; exit 1 ;;
                  esac
                  ${context.setLinkFlags}
                  shared_library="libHS${unitId}-ghc${compilerVersion}.$shared_suffix"
          ${lib.optionalString pkgs.stdenv.hostPlatform.isLinux ''
            # A splice loads this library after the local libraries it uses, and finds
            # their symbols only if it names them. Linking them would make it depend
            # on their code, so each provides an empty library with the same name.
            ${binutils}/as -o "$TMPDIR/empty.o" /dev/null
            ${binutils}/ld -shared -soname "$shared_library" -o "$iface/lib/$shared_library.name" "$TMPDIR/empty.o"
            link_flags+=(-optl-Wl,--no-as-needed)
            for conf_dir in ${lib.escapeShellArgs localIfaceConfDirs}; do
              for name in "$(dirname "$conf_dir")"/*.name; do
                test ! -e "$name" || link_flags+=("-optl$name")
              done
            done
            link_flags+=(-optl-Wl,--as-needed)
          ''}
          ${lib.optionalString pkgs.stdenv.hostPlatform.isDarwin ''
            # As on Linux. macOS also needs the symbols, which a text stub lists.
            for conf_dir in ${lib.escapeShellArgs localIfaceConfDirs}; do
              for stub in "$(dirname "$conf_dir")"/*.tbd; do
                test ! -e "$stub" || link_flags+=("-optl$stub")
              done
            done
          ''}
                  ghc "''${ghc_flags[@]}" "''${link_flags[@]}" -shared -dynamic -fclear-plugins "''${dynamic_objects[@]}" \
                    -o "$out/lib/$shared_library"
          ${lib.optionalString pkgs.stdenv.hostPlatform.isDarwin ''
            ${binutils}/nm -gUj "$out/lib/$shared_library" | sort -u > "$TMPDIR/symbols"
            test -s "$TMPDIR/symbols"
            {
              echo '--- !tapi-tbd'
              echo 'tbd-version: 4'
              echo 'targets: [ ${pkgs.stdenv.hostPlatform.darwinArch}-macos ]'
              echo "install-name: '@rpath/$shared_library'"
              echo 'exports:'
              echo '  - targets: [ ${pkgs.stdenv.hostPlatform.darwinArch}-macos ]'
              echo '    symbols:'
              sed "s/.*/      - '&'/" "$TMPDIR/symbols"
              echo '...'
            } > "$iface/lib/$shared_library.tbd"
          ''}
        ''}

                depends=()
        ${dependsShell}
        ${registerShell "$iface/lib/package.conf.d" interfaceFields}
        ${registerShell "$out/lib/package.conf.d" (interfaceFields ++ codeFields)}

                metadata=${
                  lib.escapeShellArg (
                    builtins.toJSON {
                      schema = "penance/local-library/3";
                      package = pkg.name;
                      inherit (pkg) version;
                      component = component.name;
                      lockSchema = lock.schema;
                      outputs = [
                        "iface"
                        "out"
                      ];
                      interfaceCanonicalizer = "ghc-api";
                      inherit (context) localDependencyDb;
                    }
                  )
                }
                printf '%s\n' "$metadata" > "$out/metadata.json"
                printf '%s\n' "$metadata" > "$iface/metadata.json"
      '';
in
libDrv
// {
  inherit indefinite unitId;
  # Each holds a package database with only this library: its interfaces, or also
  # its code. Users add those of `libraryClosure` too. A database that merges
  # them would be one more derivation to build after every edit.
  dbIface = libDrv.iface;
  dbFull = libDrv.out;
  inherit directLibraries;
  inherit (component) externalDepends;
}
// lib.optionalAttrs keepObjects {
  seed = {
    inherit unitId;
    inherit (hpkgs) ghc;
    inherit (libDrv) objects;
    source = context.projectedSource;
  };
}
// lib.optionalAttrs indefinite {
  # This library and the indefinite ones it includes.
  indefiniteDbs = lib.unique (
    [ "${libDrv}" ]
    ++ lib.concatMap (
      include: packageBuilds.${include.package}.components.${include.component}.indefiniteDbs
    ) (openIncludes component)
  );
  instantiate =
    filled:
    let
      inherit (component) externalDepends;
      implementations = lib.subtractLists externalDepends (
        lib.unique (
          map (hole: hole.unitId) (
            builtins.filter (hole: hole ? unitId && !(hole ? package)) (builtins.attrValues filled.holes)
          )
        )
      );
    in
    buildLocalLibrary (
      args
      // {
        component = component // {
          inherit (filled) unitId;
          indefiniteUnitId = unitId;
          instantiation = filled;
          instantiations = filled.instantiations or [ ];
          externalDepends = externalDepends ++ implementations;
          # The library cannot import an implementation it does not depend on.
          mixins =
            component.mixins
            ++ map (external: {
              unitId = external;
              modules = [ ];
            }) implementations;
        };
      }
    );
}
