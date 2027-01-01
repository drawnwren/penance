# What a package's setup script makes, or null for `build-type: Simple`:
# `source` holds new and changed files of the package, `modules/COMPONENT` the
# modules, and `flags/COMPONENT.*` the settings it chose, which `component.nix`
# reads. The script runs again after any change to the package, but builds that
# use it only see its results.
{
  lib,
  pkgs,
  componentDefaults,
  componentFlagValues,
  contentAddressedAttrs,
  dependencyPackageName,
  modulePath,
  packageRoot,
  sanitizeName,
  ...
}:

{
  hpkgs,
  externalContext,
  srcPath,
  pkg,
  packageBuilds,
  dependencyOptions,
}:
let
  root = packageRoot srcPath pkg;
  setup = pkg.setup or null;
  inherit (dependencyOptions) buildInputs nativeBuildInputs;
  # The script reads the package description, so give it every file.
  source = builtins.path {
    path = root;
    name = "penance-${sanitizeName pkg.name}-setup-source";
    filter =
      path: _type:
      !(builtins.elem (baseNameOf path) [
        ".git"
        "dist"
        "dist-newstyle"
        "result"
      ]);
  };
  flagValuesOf =
    component:
    componentFlagValues {
      inherit externalContext pkg packageBuilds;
      localDbAttr = "dbFull";
      inherit component;
    };
  scriptValues = flagValuesOf (
    componentDefaults
    // {
      name = "setup";
      inherit (setup) externalDepends;
    }
  );
  # `configure` looks for the dependencies of all components.
  componentValues = map (
    component:
    flagValuesOf (
      component
      // {
        dependencies = builtins.filter (
          dependency: dependencyPackageName dependency != pkg.name
        ) component.dependencies;
      }
    )
  ) pkg.components;
  packageDbs = lib.unique (
    lib.concatMap (
      values:
      map (unitId: "${externalContext.slices.${unitId}}/lib/package.conf.d") values.closureHackageUnitIds
      ++ map (db: "${db}/lib/package.conf.d") values.localDbs
    ) componentValues
  );
  executables = lib.unique (
    map (unitId: externalContext.packages.${unitId}) (
      builtins.filter (unitId: externalContext.packages.${unitId} or null != null) (
        lib.concatMap (component: component.externalExeDepends) pkg.components
      )
    )
  );
  has = kind: builtins.any (component: component.kind == kind) pkg.components;
  isScript = pkg.setupType == "Custom";
  # Where Cabal keeps what it makes for a component.
  buildDirsOf =
    component:
    let
      name = lib.last (lib.splitString ":" component.name);
    in
    if component.name == "lib" then
      [ "dist/build" ]
    else
      [
        "dist/build/${name}"
        "dist/build/${name}/${name}-tmp"
      ];
in
if setup == null then
  null
else if
  !builtins.elem pkg.setupType [
    "Configure"
    "Custom"
  ]
then
  throw "penanceProject: `${pkg.name}` has `build-type: ${pkg.setupType}`, which Penance does not support"
else
  pkgs.runCommandCC "penance-${sanitizeName pkg.name}-setup"
    (
      {
        nativeBuildInputs = [ hpkgs.ghc ] ++ executables ++ nativeBuildInputs;
        inherit buildInputs;
      }
      // contentAddressedAttrs
    )
    ''
      cp -R ${source} source
      chmod -R u+w source
      cd source
      export HOME="$TMPDIR"

      package_flags=()
      ${scriptValues.packageFlagsShell}
      script_flags=(${lib.escapeShellArgs scriptValues.flags} "''${package_flags[@]}")
      ${lib.optionalString (!isScript) ''
        script_flags=(-package Cabal)
        printf '%s\n' 'import Distribution.Simple'               'main = defaultMainWithHooks autoconfUserHooks' > ../Setup.hs
      ''}
      mkdir ../script ../info
      script=${if isScript then "Setup.hs" else "../Setup.hs"}
      test -e "$script" || script=Setup.lhs
      ghc "''${script_flags[@]}" -outputdir ../script "$script" -o ../setup
      ghc "''${script_flags[@]}" ${lib.optionalString isScript "-package Cabal -package filepath"} -outputdir ../info ${./tools/SetupInfo.hs} -o ../setup-info

      ../setup configure --builddir=dist --prefix=/homeless-shelter \
        --with-compiler="$(command -v ghc)" --with-hc-pkg="$(command -v ghc-pkg)" \
        ${lib.escapeShellArgs (
          map (db: "--package-db=${db}") packageDbs
          ++ lib.optional (setup.flags != [ ]) "--flags=${lib.concatStringsSep " " setup.flags}"
          ++ lib.optional (has "test-suite") "--enable-tests"
          ++ lib.optional (has "benchmark") "--enable-benchmarks"
          ++ map (input: "--extra-include-dirs=${lib.getDev input}/include") buildInputs
          ++ map (input: "--extra-lib-dirs=${lib.getLib input}/lib") buildInputs
        )}

      mkdir -p "$out/source" "$out/flags" "$out/modules"
      # `configure` scripts write in the build directory, or in the package
      # with older versions of Cabal.
      copy_new() {
        (cd "$1" && find . -type f "''${@:2}" \
          ! -name config.log ! -name config.status ! -name config.cache ! -path '*/autom4te.cache/*' -print) \
          | while IFS= read -r file; do
            if ! cmp -s "$1/$file" "${source}/$file"; then
              install -D "$1/$file" "$out/source/$file"
            fi
          done
      }
      build_info=()
      for file in dist/build/*.buildinfo ./*.buildinfo; do
        test ! -e "$file" || test "''${#build_info[@]}" -gt 0 || build_info=("$file")
      done
      test ! -d dist/build || copy_new dist/build ! -path '*/autogen/*' ! -path '*/global-autogen/*' ! -name '*.buildinfo'
      copy_new . ! -path './dist/*' ! -name '*.buildinfo'
      ../setup-info dist "$out/flags" "''${build_info[@]}"

      # Modules nobody wrote. Preprocessors only run during `build`.
      built=""
      find_module() {
        local module="$1" directory
        for directory in "''${@:2}"; do
          if [ -f "$directory/$module" ]; then
            printf '%s' "$directory/$module"
            return
          fi
        done
      }
      ${lib.concatMapStrings (
        component:
        let
          name = sanitizeName component.name;
          dirs =
            lib.concatMap (dir: [
              "${dir}/autogen"
              dir
            ]) (buildDirsOf component)
            ++ [
              "dist/build/global-autogen"
            ]
            ++ component.sourceDirs;
          autogenDirs = map (dir: "${dir}/autogen") (buildDirsOf component) ++ [
            "dist/build/global-autogen"
          ];
        in
        ''
          mkdir -p "$out/modules/${name}"
          for module in ${lib.escapeShellArgs (map modulePath (setup.missing.${component.name} or [ ]))}; do
            found="$(find_module "$module" ${lib.escapeShellArgs dirs})"
            if [ -z "$found" ] && [ -z "$built" ]; then
              ../setup build --builddir=dist
              built=1
              found="$(find_module "$module" ${lib.escapeShellArgs dirs})"
            fi
            if [ -z "$found" ]; then
              echo "penanceProject: the setup script of ${pkg.name} did not make $module for ${component.name}" >&2
              exit 1
            fi
            install -D -m 644 "$found" "$out/modules/${name}/$module"
          done
          # Anything else there, such as headers.
          for directory in ${lib.escapeShellArgs autogenDirs}; do
            test -d "$directory" || continue
            (cd "$directory" && find . -type f ! -name cabal_macros.h ! -name 'Paths_*.hs' ! -name 'PackageInfo_*.hs') \
              | while IFS= read -r file; do
                install -D -m 644 "$directory/$file" "$out/modules/${name}/$file"
              done
          done
          # The lock already lists those of the .cabal file.
          { grep -vxFf ${pkgs.writeText "listed" (lib.concatLines component.foreignSources)} "$out/flags/${name}.foreign-sources" || true; } > ../extra
          # Cabal also looks for sources where it builds.
          : > "$out/flags/${name}.foreign-sources"
          while IFS= read -r file; do
            file="''${file#dist/build/}"
            # Builds only see files that the lock lists, and these.
            if [ -f "$file" ]; then
              install -D -m 644 "$file" "$out/source/$file"
            else
              install -D -m 644 "dist/build/$file" "$out/source/$file"
            fi
            printf "%s\n" "$file" >> "$out/flags/${name}.foreign-sources"
          done < ../extra
          for directory in "$out/modules/${name}" ${
            lib.concatMapStringsSep " " (dir: ''"$out/source/"${lib.escapeShellArg dir}'') component.includeDirs
          }; do
            printf "%s\n" "$directory" >> "$out/flags/${name}.include-dirs"
          done
        ''
      ) pkg.components}
    ''
