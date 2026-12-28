{
  lib,
  # This function itself, for building instantiations.
  buildLocalLibrary,
  pkgs,
  ifaceCanonicalizer,
  modulePath,
  componentDependencyNames,
  componentFlagValues,
  componentUnitBuilds,
  hasDefiniteLibrary,
  componentHoles,
  generatedSourceDirs,
  holeProviderShell,
  installedUnitId,
  openIncludes,
  stdDevGhcOptions,
  parallelMakeFlags,
  seedObjectsFor,
  explainSplices,
  componentSourceProjection,
  shellArrayLines,
  heredocLines,
  libraryClosure,
  contentAddressedAttrs,
  componentExtensionFlags,
  componentCabalGhcOptions,
  componentNeedsFullDb,
  componentHaskellForeignFlags,
  componentCCompileFlags,
  componentLinkFlags,
  componentResolvedIncludeDirs,
  componentResolvedExtraLibDirs,
  componentResolvedFrameworkDirs,
  sanitizeName,
  packageSetup,
}:

{
  hpkgs,
  srcPath,
  lock,
  ghcOptions,
  pkg,
  component,
  componentBuilds,
  packageBuilds,
  externalContext,
  dependencyOptions,
  # The same component built from an earlier source tree, or null.
  previous ? null,
  # Keep GHC's output for a later build's `previous`.
  keepObjects ? false,
  # Whether other components need the dynamic version; see `dynamicPackages`.
  dynamic ? true,
}@args:
let
  inherit (dependencyOptions) buildInputs nativeBuildInputs;
  inherit (component) unitId;
  # Backpack. A library with signatures is indefinite and is only typechecked;
  # `instantiate` builds it with the holes filled. `component.instantiation` is
  # set on such a build.
  signatures = component.signatures or [ ];
  allHoles = componentHoles component;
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
      common_flags+=(
        -this-component-id ${lib.escapeShellArg (component.indefiniteUnitId or unitId)}
        -instantiated-with "$hole_assignments"
      )
    ''
    + lib.concatMapStrings (hole: ''
      mkdir -p "$(dirname ${lib.escapeShellArg "../inherited/${signaturePath hole}"})"
      printf '%s\n' '{-# OPTIONS_GHC -w #-}' '{-# LANGUAGE NoImplicitPrelude #-}' ${lib.escapeShellArg "signature ${hole} where"} \
        > ${lib.escapeShellArg "../inherited/${signaturePath hole}"}
      common_flags+=(-i../inherited)
    '') inheritedSignatures
  );
  signaturePath = hole: "${lib.replaceStrings [ "." ] [ "/" ] hole}.hsig";
  unitBuilds =
    map (unit: unit.build) (componentUnitBuilds {
      inherit component packageBuilds;
    })
    ++ holeBuilds;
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
  setupFile = extension: "${setup}/flags/${sanitizeName component.name}.${extension}";
  setupFlags = extension: lib.optional (setup != null) "@${setupFile extension}";
  # Words for the package database that only the setup script knows.
  setupWords =
    extension: lib.optionalString (setup != null) " $(tr '\n' ' ' < ${setupFile extension})";
  sourceDirs =
    component.sourceDirs or [ "." ]
    ++ generatedSourceDirs {
      inherit
        hpkgs
        externalContext
        srcPath
        pkg
        component
        buildInputs
        setup
        ;
    };
  moduleNames = component.modules or [ ];
  modulePaths = map modulePath (moduleNames ++ signatures);
  dependencyNames = componentDependencyNames component;
  compileLocalDbAttr = if componentNeedsFullDb component then "dbFull" else "dbIface";
  flagValues = componentFlagValues {
    inherit
      externalContext
      pkg
      component
      componentBuilds
      packageBuilds
      ;
    localDbAttr = compileLocalDbAttr;
    spliceDepends = component.spliceDepends or null;
  };
  flags =
    flagValues.flags
    ++ lib.concatMap (build: [
      "-package-db"
      "${build.${compileLocalDbAttr}}/lib/package.conf.d"
    ]) (libraryClosure holeBuilds)
    # GHC checks each implementation against the indefinite library's signatures.
    ++ lib.optionals (instantiation != null) (
      lib.concatMap (confDir: [
        "-package-db"
        confDir
      ]) componentBuilds.${component.name}.indefiniteConfDirs
    )
    ++ componentExtensionFlags component
    ++ componentHaskellForeignFlags component
    ++ map (input: "-I${lib.getDev input}/include") buildInputs
    ++ stdDevGhcOptions
    ++ componentCabalGhcOptions component
    ++ setupFlags "ghc"
    ++ ghcOptions;
  cSources = component.cSources or [ ];
  cCompileFlags =
    componentCCompileFlags component
    ++ map (input: "-optc-I${lib.getDev input}/include") buildInputs
    ++ setupFlags "cc";
  hackageConfDirs = map (
    externalUnitId: "${externalContext.slices.${externalUnitId}}/lib/package.conf.d"
  ) flagValues.closureHackageUnitIds;
  localDeps = builtins.filter (
    name:
    name != pkg.name
    && builtins.hasAttr name packageBuilds
    && hasDefiniteLibrary packageBuilds.${name}.components
  ) dependencyNames;
  directLibraries = map (package: packageBuilds.${package}.components.lib) localDeps ++ unitBuilds;
  localIfaceConfDirs = map (build: "${build.dbIface}/lib/package.conf.d") (
    libraryClosure directLibraries
  );
  dependencyConfDirs = hackageConfDirs ++ localIfaceConfDirs;
  registrationDbFlags = lib.concatMap (confDir: [
    "--package-db"
    confDir
  ]) dependencyConfDirs;
  binutils = "${pkgs.stdenv.cc.bintools.bintools}/bin";
  projectedSource = componentSourceProjection srcPath pkg component;
  nativeLinkFlags =
    componentLinkFlags projectedSource component
    ++ lib.concatMap (input: [
      "-L${lib.getLib input}/lib"
      "-optl-Wl,-rpath,${lib.getLib input}/lib"
    ]) buildInputs
    ++ setupFlags "ld";
  resolvedIncludeDirs =
    componentResolvedIncludeDirs projectedSource component
    ++ lib.optionals (setup != null) (componentResolvedIncludeDirs "${setup}/source" component);
  resolvedExtraLibDirs = componentResolvedExtraLibDirs projectedSource component;
  resolvedFrameworkDirs = componentResolvedFrameworkDirs projectedSource component;
  bootDependsShell = lib.concatMapStringsSep "\n" (externalUnitId: ''
    dependency_id="$(${installedUnitId externalContext externalUnitId})"
    test "$(printf '%s\n' "$dependency_id" | wc -w | tr -d ' ')" = 1
    depends+=("$dependency_id")
  '') flagValues.directBootUnitIds;
  hackageDependsShell = lib.concatMapStringsSep "\n" (externalUnitId: ''
    dependency_id="$(cat ${externalContext.slices.${externalUnitId}}/installed-id)"
    test -n "$dependency_id"
    depends+=("$dependency_id")
  '') flagValues.directHackageUnitIds;
  localDependsShell =
    lib.concatMapStrings (package: ''
      depends+=(${lib.escapeShellArg packageBuilds.${package}.components.lib.unitId})
    '') localDeps
    + lib.concatMapStrings (build: ''
      depends+=(${lib.escapeShellArg build.unitId})
    '') unitBuilds;
  seed = seedObjectsFor {
    inherit
      hpkgs
      externalContext
      component
      previous
      flagValues
      dependencyOptions
      ;
    ghcOptions = componentCabalGhcOptions component ++ ghcOptions;
    modules = moduleNames;
  };
  # Programs on Darwin link shared libraries.
  shared = dynamic || pkgs.stdenv.hostPlatform.isDarwin;
  packageName =
    "penance-${sanitizeName pkg.name}-${sanitizeName component.name}"
    + lib.optionalString (instantiation != null) "-${lib.last (lib.splitString "+" unitId)}";
  canonicalizer =
    if ifaceCanonicalizer == null then
      throw "penanceProject: libraries require ifaceCanonicalizer"
    else
      ifaceCanonicalizer;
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
            canonicalizer
            pkgs.findutils
          ]
          ++ nativeBuildInputs;
          inherit buildInputs;
          passthru.localDependencyDb = compileLocalDbAttr;
        }
        // seed.attrs
        // contentAddressedAttrs
      )
      ''
                mkdir -p "$out/lib" "$iface/lib/ghc/${unitId}" build foreign-build
                cp -R ${projectedSource} source
                chmod -R u+w source
                ${lib.optionalString (
                  setup != null
                ) "cp -R ${setup}/source/. source && chmod -R u+w source"}
                cd source

                common_flags=(
        ${shellArrayLines (
          flags
          ++ [
            "-this-unit-id"
            unitId
          ]
          # Splices run this component's own modules. Without dynamic objects GHC
          # interprets them, which is much quicker than compiling twice.
          ++ lib.optional (!indefinite && shared) "-dynamic-too"
          ++ lib.optional (!indefinite && !shared && componentNeedsFullDb component) "-fprefer-byte-code"
          ++ map (dir: "-i${dir}") sourceDirs
          ++ [
            "-odir"
            "../build"
            "-hidir"
            "../build"
            "-outputdir"
            "../build"
          ]
        )}
                )
                package_flags=()
        ${flagValues.packageFlagsShell}
        ${holeAssignmentsShell}
                common_flags+=("''${package_flags[@]}")
                dynamic_library_path=${lib.escapeShellArg (lib.concatStringsSep ":" flagValues.localDynamicLibraryDirs)}
                export DYLD_LIBRARY_PATH="$dynamic_library_path''${DYLD_LIBRARY_PATH:+:$DYLD_LIBRARY_PATH}"
                export LD_LIBRARY_PATH="$dynamic_library_path''${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"

                module_sources=()
                while IFS= read -r module_path; do
                  test -n "$module_path" || continue
                  found=""
                  while IFS= read -r source_dir; do
                    for candidate in "$source_dir/$module_path" "$source_dir/''${module_path%.hs}.lhs" "$source_dir/''${module_path%.hs}.hsig"; do
                      if [ -f "$candidate" ]; then
                        found="$candidate"
                        break 2
                      fi
                    done
                  done <<'SOURCE_DIRS'
        ${heredocLines sourceDirs}
        SOURCE_DIRS
                  if [ -z "$found" ]; then
                    echo "penanceProject: no source found for module $module_path" >&2
                    exit 1
                  fi
                  module_sources+=("$found")
                done <<'MODULES'
        ${heredocLines modulePaths}
        MODULES
                module_sources+=(${
                  lib.escapeShellArgs (map (hole: "../inherited/${signaturePath hole}") inheritedSignatures)
                })

                ${lib.optionalString indefinite ''
                  ghc --make -no-link -fno-code -fwrite-interface "''${common_flags[@]}" "''${module_sources[@]}"
                  cp -R ../build "$out/lib/interfaces"
                  mkdir -p "$out/lib/package.conf.d"
                  cat > "$out/lib/package.conf.d/${unitId}.conf" <<CONF
                  name: ${pkg.name}
                  version: ${pkg.version}
                  id: ${unitId}
                  key: ${unitId}
                  indefinite: True
                  instantiated-with: $hole_assignments
                  signatures: ${lib.concatStringsSep " " signatures}
                  exposed: True
                  exposed-modules: ${lib.concatStringsSep " " moduleNames}
                  import-dirs: $out/lib/interfaces
                  CONF
                  ghc-pkg --package-db "$out/lib/package.conf.d" recache
                  exit 0
                ''}
                ${seed.script}${explainSplices component ''ghc --make -no-link ${parallelMakeFlags} "''${common_flags[@]}" "''${module_sources[@]}"''}${lib.optionalString keepObjects "\ncp -a ../build \"$objects\""}

                c_flags=(
        ${shellArrayLines cCompileFlags}
                )
                c_source_index=0
                while IFS= read -r c_source; do
                  test -n "$c_source" || continue
                  test -f "$c_source"
                  ghc -c "''${c_flags[@]}" "$c_source" \
                    -o "../foreign-build/c-source-$c_source_index.o"
                  c_source_index=$((c_source_index + 1))
                done ${
                  if setup == null then "<<'C_SOURCES'" else "< <(cat - ${setupFile "c-sources"} <<'C_SOURCES'"
                }
        ${heredocLines cSources}
        C_SOURCES
                ${lib.optionalString (setup != null) ")"}

                compiler_version="$(ghc --numeric-version)"
                iface_version="$(printf '%s' "$compiler_version" | tr -d .)"
                case "$iface_version" in
                  ""|*[!0-9]*)
                    echo "penanceProject: cannot derive interface version from GHC $compiler_version" >&2
                    exit 1
                    ;;
                esac

                # Dependents stop at an interface that did not change.
                penance-iface-canon --tree "$(cd ../build && pwd)" "$iface/lib/ghc/${unitId}" \
                  --expect-version "$iface_version"
                find ../build -name '*.o' -type f | sort > "$TMPDIR/objects"
                object_args=()
                while IFS= read -r object; do
                  test -n "$object" || continue
                  object_args+=("$object")
                done < "$TMPDIR/objects"
                while IFS= read -r object; do
                  test -n "$object" || continue
                  object_args+=("$object")
                done < <(find ../foreign-build -name '*.o' -type f | sort)
                ${binutils}/ar rcs "$out/lib/libHS${unitId}.a" "''${object_args[@]}"

        ${lib.optionalString shared ''
                  find ../build -name '*.dyn_o' -type f | sort > "$TMPDIR/dynamic-objects"
                  dynamic_object_args=()
                  while IFS= read -r object; do
                    test -n "$object" || continue
                    dynamic_object_args+=("$object")
                  done < "$TMPDIR/dynamic-objects"
                  while IFS= read -r object; do
                    test -n "$object" || continue
                    dynamic_object_args+=("$object")
                  done < <(find ../foreign-build -name '*.o' -type f | sort)
                  test "''${#dynamic_object_args[@]}" -gt 0
                  case "$(uname -s)" in
                    Darwin) shared_suffix=dylib ;;
                    Linux) shared_suffix=so ;;
                    *) echo "penanceProject: unsupported shared-library platform $(uname -s)" >&2; exit 1 ;;
                  esac
                  native_link_flags=(
          ${shellArrayLines nativeLinkFlags}
                  )
                  shared_library="libHS${unitId}-ghc''${compiler_version}.$shared_suffix"
          ${lib.optionalString pkgs.stdenv.hostPlatform.isLinux ''
            # A splice loads this library after the local libraries it uses, and finds
            # their symbols only if it names them. Linking them would make it depend
            # on their code, so each provides an empty library with the same name.
            ${binutils}/as -o "$TMPDIR/empty.o" /dev/null
            ${binutils}/ld -shared -soname "$shared_library" -o "$iface/lib/$shared_library.name" "$TMPDIR/empty.o"
            native_link_flags+=(-optl-Wl,--no-as-needed)
            for conf_dir in ${lib.escapeShellArgs localIfaceConfDirs}; do
              for name in "$(dirname "$conf_dir")"/*.name; do
                test ! -e "$name" || native_link_flags+=("-optl$name")
              done
            done
            native_link_flags+=(-optl-Wl,--as-needed)
          ''}
          ${lib.optionalString pkgs.stdenv.hostPlatform.isDarwin ''
            # As on Linux. macOS also needs the symbols, which a text stub lists.
            for conf_dir in ${lib.escapeShellArgs localIfaceConfDirs}; do
              for stub in "$(dirname "$conf_dir")"/*.tbd; do
                test ! -e "$stub" || native_link_flags+=("-optl$stub")
              done
            done
          ''}
                  ghc "''${common_flags[@]}" "''${native_link_flags[@]}" -shared -dynamic "''${dynamic_object_args[@]}" \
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
        ${bootDependsShell}
        ${hackageDependsShell}
        ${localDependsShell}

        cat > iface.conf <<EOF
        name: ${pkg.name}
        version: ${pkg.version}
        id: ${unitId}
        key: ${unitId}${lib.optionalString (allHoles != [ ]) "\ninstantiated-with: $hole_assignments"}
        exposed: True
        exposed-modules: ${lib.concatStringsSep " " moduleNames}
        import-dirs: $iface/lib/ghc/${unitId}
        include-dirs: ${lib.concatStringsSep " " resolvedIncludeDirs}
        includes: ${
          lib.concatStringsSep " " ((component.includes or [ ]) ++ (component.installIncludes or [ ]))
        }
        library-dirs:
        hs-libraries:
        depends: ''${depends[*]}
        EOF

        cat > full.conf <<EOF
        name: ${pkg.name}
        version: ${pkg.version}
        id: ${unitId}
        key: ${unitId}${lib.optionalString (allHoles != [ ]) "\ninstantiated-with: $hole_assignments"}
        exposed: True
        exposed-modules: ${lib.concatStringsSep " " moduleNames}
        import-dirs: $iface/lib/ghc/${unitId}
        include-dirs: ${lib.concatStringsSep " " resolvedIncludeDirs}
        includes: ${
          lib.concatStringsSep " " ((component.includes or [ ]) ++ (component.installIncludes or [ ]))
        }
        library-dirs: $out/lib ${lib.concatStringsSep " " resolvedExtraLibDirs}${setupWords "library-dirs"}
        dynamic-library-dirs: $out/lib ${lib.concatStringsSep " " resolvedExtraLibDirs}${setupWords "library-dirs"}
        hs-libraries: HS${unitId}
        extra-libraries: ${
          lib.concatStringsSep " " (component.extraLibs or [ ])
        }${setupWords "extra-libraries"}
        ld-options: ${lib.concatStringsSep " " (component.ldOptions or [ ])}${setupWords "ld-options"}
        framework-dirs: ${lib.concatStringsSep " " resolvedFrameworkDirs}
        frameworks: ${lib.concatStringsSep " " (component.frameworks or [ ])}
        depends: ''${depends[*]}
        EOF

                ghc-pkg init "$iface/lib/package.conf.d"
                dependency_package_dbs=(
        ${shellArrayLines registrationDbFlags}
                )
                ghc-pkg "''${dependency_package_dbs[@]}" --package-db "$iface/lib/package.conf.d" register iface.conf
                ghc-pkg --package-db "$iface/lib/package.conf.d" field ${pkg.name} exposed-modules --simple-output >/dev/null

                ghc-pkg init "$out/lib/package.conf.d"
                ghc-pkg "''${dependency_package_dbs[@]}" --package-db "$out/lib/package.conf.d" register full.conf
                ghc-pkg --package-db "$out/lib/package.conf.d" field ${pkg.name} exposed-modules --simple-output >/dev/null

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
                      interfaceCanonicalizer = "ghc-wasm";
                      localDependencyDb = compileLocalDbAttr;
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
  externalDepends = component.externalDepends or [ ];
}
// lib.optionalAttrs keepObjects {
  seed = {
    inherit unitId;
    inherit (hpkgs) ghc;
    inherit (libDrv) objects;
    source = projectedSource;
  };
}
// lib.optionalAttrs indefinite {
  # This library and the indefinite ones it includes.
  indefiniteConfDirs = lib.unique (
    [ "${libDrv}/lib/package.conf.d" ]
    ++ lib.concatMap (
      include: packageBuilds.${include.package}.components.${include.component}.indefiniteConfDirs
    ) (openIncludes component)
  );
  instantiate =
    filled:
    let
      externalDepends = component.externalDepends or [ ];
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
            (component.mixins or [ ])
            ++ map (external: {
              unitId = external;
              modules = [ ];
            }) implementations;
        };
      }
    );
}
