# Builds an executable, test suite, benchmark or foreign library. One derivation
# compiles its modules, and another links them: the code of a library can change
# without compiling its users again.
{
  lib,
  pkgs,
  bytecodeSpliceFlags,
  componentBinName,
  componentContext,
  contentAddressedAttrs,
  explainSplices,
  foreignLibraryNames,
  linksDynamically,
  modulePath,
  parallelMakeFlags,
  runtimeWrapperArgsFor,
  seedObjectsFor,
  shellArrayLines,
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
  packageBuilds,
  externalContext,
  dependencyOptions,
  previous ? null,
  ...
}:
let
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
  isForeignLibrary = component.kind == "foreign-library";
  # What GHC compiles, with everything these import.
  rootPaths = map modulePath (if isForeignLibrary then component.modules else [ component.main ]);
  dynamicObjects =
    if isForeignLibrary then linksDynamically component else pkgs.stdenv.hostPlatform.isDarwin;
  names = foreignLibraryNames component;
  binName = componentBinName component;
  linkValues = context.flagValues { localDbAttr = "dbFull"; };
  programFlags =
    lib.optional dynamicObjects "-dynamic"
    ++ lib.optionals isForeignLibrary (
      [
        "-shared"
        "-no-hs-main"
        "-flink-rts"
      ]
      ++ (
        if pkgs.stdenv.hostPlatform.isDarwin then
          [
            "-dylib-install-name"
            "@rpath/${names.soname}"
          ]
        else
          [ "-optl-Wl,-soname,${names.soname}" ]
          # Only the RTS uses this symbol of `ghc-internal`, which comes earlier in
          # the link. GNU ld would leave it undefined, and the library unusable.
          ++ lib.optional (!dynamicObjects) "-optl-Wl,-u,init_ghc_hs_iface"
      )
    );
  runtimeWrapperArgs = runtimeWrapperArgsFor dependencyOptions;
  wrapped = runtimeWrapperArgs != [ ] && !isForeignLibrary;
  runField =
    if component.kind == "test-suite" then
      "test"
    else if component.kind == "benchmark" then
      "benchmark"
    else
      "output";
  # A lone Main is as quick to compile as to check. It also compiles in the
  # link derivation: that spares the binary cache lookups of another build, but
  # Main is compiled again when only the code of a library changed.
  onlyMain = !isForeignLibrary && lib.all (module: module == component.main) component.modules;
  seed = seedObjectsFor {
    inherit context;
    previous = if onlyMain then null else previous;
    flagValues = context.compileValues;
    # Written below: a module Main no longer needs must not be linked.
    modules = null;
  };
  metadataFor =
    schema: values: extra:
    lib.escapeShellArg (
      builtins.toJSON (
        {
          inherit schema;
          package = pkg.name;
          inherit (pkg) version;
          component = component.name;
          inherit (component) kind;
          lockSchema = lock.schema;
          inherit (values) directHackageUnitIds;
        }
        // extra
      )
    );
  # Writes the objects and their list to `$out`.
  compileScript = ''
    mkdir -p "$out/build"
    ${context.enterSource context.projectedSource}
    ${context.setSourceDirs}
    ${context.setFlags context.compileValues}
    ghc_flags+=(
    ${shellArrayLines (
      lib.optionals isForeignLibrary [
        "-fPIC"
        "-fexternal-dynamic-refs"
      ]
      ++ (if dynamicObjects then [ "-dynamic-too" ] else bytecodeSpliceFlags component)
      ++ [
        "-outputdir"
        "../build"
      ]
    )}
      "''${source_dirs[@]/#/-i}"
    )
    ${context.setLibraryPath context.compileValues}

    find_sources ${lib.escapeShellArgs rootPaths}
    ${lib.optionalString (seed.script != "") ''
      ghc -M -dep-suffix "" -dep-makefile ../modules.mk "''${ghc_flags[@]}" -fclear-plugins "''${found_sources[@]}"
      sed -n 's#^\.\./build/\(.*\)\.o : .*#\1#p' ../modules.mk | sort -u > ../modules
      ${seed.script}
    ''}
    ${explainSplices component ''ghc --make -no-link ${parallelMakeFlags} "''${ghc_flags[@]}" "''${found_sources[@]}"''}
    ${context.compileForeign}

    (cd ../build && find . \( -name '*.o' -o -name '*.dyn_o' -o -name '*.hi' -o -name '*.dyn_hi' -o -name '*_stub.h' \) -type f \
      -exec cp --parents -t "$out/build" {} +)
    cp -R ../foreign-build "$out/foreign"
    {
      find "$out/build" -name '${if dynamicObjects then "*.dyn_o" else "*.o"}' -type f
      find "$out/foreign" -name '*.o' -type f
    } | sort > "$out/objects"
    test -s "$out/objects"

    printf '%s\n' ${
      metadataFor "penance/local-program-compile/1" context.compileValues {
        inherit (context) localDependencyDb;
      }
    } > "$out/metadata.json"
  '';
  compileDrv = pkgs.runCommand "penance-${context.name}-compile" (
    {
      nativeBuildInputs = [
        hpkgs.ghc
        pkgs.findutils
      ]
      ++ context.nativeBuildInputs;
      inherit (dependencyOptions) buildInputs;
      passthru = { inherit (context) localDependencyDb; };
    }
    // seed.attrs
    // contentAddressedAttrs
  ) compileScript;
  linkDrv =
    pkgs.runCommand "penance-${context.name}"
      (
        {
          nativeBuildInputs = [
            hpkgs.ghc
          ]
          ++ context.nativeBuildInputs
          ++ lib.optional wrapped pkgs.makeWrapper;
          inherit (dependencyOptions) buildInputs;
        }
        // contentAddressedAttrs
      )
      ''
        mkdir -p "$out/${if isForeignLibrary then "lib" else "bin"}"

        ${
          if onlyMain then
            ''
              (
                out="$PWD/compiled"
                mkdir compile
                cd compile
                ${compileScript}
              )
              compiled="$PWD/compiled"
            ''
          else
            "compiled=${compileDrv}"
        }
        # GHC records these paths in the program, which would then keep the
        # objects in its closure and depend on how they were built.
        ln -s "$compiled" objects
        mapfile -t objects < "$compiled/objects"

        . ${./tools/component.sh}
        ${context.setFlags linkValues}
        ${context.setLinkFlags}
        # GHC would load the plugins here too, and for that link the objects into a
        # shared library, which those of a program cannot be.
        link_flags+=("''${common_flags[@]}" ${lib.escapeShellArgs programFlags} -fclear-plugins)

        ghc "''${link_flags[@]}" "''${objects[@]/#"$compiled"/objects}" -o "$out/${
          if isForeignLibrary then "lib/${names.file}" else "bin/${binName}"
        }"
        ${lib.optionalString isForeignLibrary ''
          for link in ${names.soname} ${names.link}; do
            test -e "$out/lib/$link" || ln -s ${names.file} "$out/lib/$link"
          done
        ''}
        ${lib.optionalString wrapped ''
          wrapProgram "$out/bin/${binName}" ${lib.escapeShellArgs runtimeWrapperArgs}
        ''}
        ${lib.optionalString (runExecutables && !isForeignLibrary) ''
          "$out/bin/${binName}" > "$out/${runField}.txt"
        ''}

        printf '%s\n' ${metadataFor "penance/local-program-link/1" linkValues { }} > "$out/metadata.json"
      '';
in
linkDrv
// {
  compile = compileDrv;
  seed = {
    inherit (component) unitId;
    inherit (hpkgs) ghc;
    objects = "${compileDrv}/build";
    source = context.projectedSource;
  };
}
