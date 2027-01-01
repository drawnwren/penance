{
  lib,
  pkgs,
  plannerWasm ? ./planner.wasm,
  penancePlanner ? null,
  repent ? null,
}:

let
  lowerProject = import ./shim.nix {
    inherit lib plannerWasm;
  };

  lowerPackageSet =
    rawPackageSet:
    assert lib.assertMsg (
      rawPackageSet.schema or null == "penance/package-set/2"
    ) "penance package set: expected schema `penance/package-set/2`";
    let
      lowerRecipe =
        name: version: flagHash: recipe:
        assert lib.assertMsg (
          recipe ? flagHash && recipe ? nixExpression && recipe ? sdist
        ) "penance package set: package `${name}` is missing locked recipe fields";
        assert lib.assertMsg (
          recipe.flagHash == flagHash
        ) "penance package set: package `${name}` recipe key does not match its flagHash";
        assert lib.assertMsg (
          recipe.nixExpression == "${name}-${version}-${flagHash}.nix"
        ) "penance package set: package `${name}` has an invalid nixExpression";
        {
          inherit (recipe)
            flagHash
            nixExpression
            sdist
            ;
          flags = recipe.flags or { };
        }
        // lib.optionalAttrs (recipe ? relaxedBounds) { inherit (recipe) relaxedBounds; };
      lowerPackage =
        name: package:
        assert lib.assertMsg (name != "") "penance package set: package name is required";
        assert lib.assertMsg (
          package ? version && package.version != ""
        ) "penance package set: package `${name}` version is required";
        assert lib.assertMsg (
          package ? recipes && package.recipes != { }
        ) "penance package set: package `${name}` has no locked recipes";
        {
          inherit (package) version;
          recipes = builtins.mapAttrs (lowerRecipe name package.version) package.recipes;
        };
      packages = builtins.mapAttrs lowerPackage (
        rawPackageSet.packages or (throw "penance package set: packages are required")
      );
    in
    {
      compiler = rawPackageSet.compiler or (throw "penance package set: compiler is required");
      indexState = rawPackageSet.indexState or (throw "penance package set: indexState is required");
      inherit packages;
      schema = "penance/package-set/2";
      stackage = rawPackageSet.stackage or null;
    };

  packageSetHashFor =
    packageSetData: "sha256:${builtins.hashString "sha256" (builtins.toJSON packageSetData)}";

  packageSetFor =
    {
      source,
      hackageNix,
      overrides ? { },
    }:
    let
      rawPackageSet = import source;
      data = lowerPackageSet rawPackageSet;
      basePackages = data.packages;
      overlay = if builtins.isFunction overrides then overrides else _final: _previous: overrides;
      packages = lib.fix (
        final:
        let
          changed = overlay final basePackages;
        in
        basePackages // builtins.mapAttrs (name: value: (basePackages.${name} or { }) // value) changed
      );
      metadata = {
        _type = "penance-package-set";
        inherit
          data
          hackageNix
          source
          ;
        inherit (data)
          compiler
          indexState
          schema
          stackage
          ;
        hash = packageSetHashFor data;
      };
    in
    packages
    // {
      __penance = metadata;
      overrideScope =
        extension:
        packageSetFor {
          inherit source hackageNix;
          overrides = lib.composeExtensions overlay (
            if builtins.isFunction extension then extension else _final: _previous: extension
          );
        };
    };

  validatePackageSetLock =
    packageSet: lock:
    let
      metadata = packageSet.__penance or { };
      hackageUnits = builtins.filter (unit: unit.source == "hackage") (lock.externalUnits or [ ]);
      mismatches = builtins.filter (
        unit:
        let
          package = metadata.data.packages.${unit.name} or null;
          recipe = if package == null then null else package.recipes.${unit.flagHash} or null;
          expected =
            if recipe == null then
              null
            else
              recipe
              // {
                inherit (unit) name;
                inherit (package) version;
              };
          actual = {
            inherit (unit)
              flagHash
              flags
              name
              nixExpression
              sdist
              version
              ;
          }
          // lib.optionalAttrs (unit ? relaxedBounds) { inherit (unit) relaxedBounds; };
        in
        expected == null || expected != actual
      ) hackageUnits;
    in
    assert lib.assertMsg (
      metadata._type or null == "penance-package-set"
    ) "penanceProject: packageSet must come from penance.lib.<system>.packageSet";
    assert lib.assertMsg (
      lock.packageSetHash or null == metadata.hash
    ) "penanceProject: project lock does not reference package set `${metadata.hash}`";
    assert lib.assertMsg (
      lock.compiler == metadata.compiler
    ) "penanceProject: project lock compiler does not match the package set";
    assert lib.assertMsg (
      lock.indexState == metadata.indexState
    ) "penanceProject: project lock indexState does not match the package set";
    assert lib.assertMsg (mismatches == [ ])
      "penanceProject: Hackage unit `${(builtins.head mismatches).name}` is not permitted by the package set";
    lock;

  # Every Haskell output, so that dependents stop at unchanged inputs.
  contentAddressedAttrs = {
    __contentAddressed = true;
    outputHashMode = "recursive";
    outputHashAlgo = "sha256";
  };

  compilerAttrFor =
    compiler:
    let
      version = lib.removePrefix "ghc-" compiler;
      packageAttr = "ghc${lib.replaceStrings [ "." ] [ "" ] version}";
    in
    if !lib.hasPrefix "ghc-" compiler || version == "" then
      throw "penanceProject: malformed compiler identifier `${compiler}`"
    else if lib.versionOlder version "9.12" then
      # The first release with `-fobject-determinism`.
      throw
        "penanceProject: `${compiler}` is too old; Penance needs GHC 9.12 or newer. Change `compiler`, then run `repent`"
    else if !(builtins.elem (lib.versions.majorMinor version) canonicalSeries) then
      throw "penanceProject: `${compiler}` is not supported; Penance can canonicalize the interfaces of GHC ${lib.concatStringsSep " and " canonicalSeries}"
    else
      packageAttr;

  # The canonicalizer uses the GHC API, which changes between series.
  canonicalSeries = [
    "9.12"
    "9.14"
  ];

  # `-fobject-determinism` keeps parallel output identical at any core count.
  # Without it, symbol names depend on how the modules were scheduled.
  # All of GHC's threads stop to collect garbage; more memory makes that rarer.
  parallelMakeFlags = ''-fobject-determinism -j"$NIX_BUILD_CORES" +RTS -A32m -n4m -RTS'';

  compilerPackagesFor =
    compiler:
    let
      packageAttr = compilerAttrFor compiler;
    in
    if builtins.hasAttr packageAttr pkgs.haskell.packages then
      builtins.getAttr packageAttr pkgs.haskell.packages
    else
      throw "penanceProject: compiler `${compiler}` is unavailable as pkgs.haskell.packages.${packageAttr}";

  compilerToolNames = [
    "cabal-fmt"
    "cabal-install"
    "fourmolu"
    "ghcid"
    "haskell-language-server"
    "hlint"
    "hoogle"
    "ormolu"
  ];

  # Nixpkgs' HLS propagates a bare GHC. In a shell it would come before the
  # project's GHC on PATH, and hide the Hackage packages from HLS and the user.
  withoutPropagatedGhc =
    tool:
    pkgs.runCommand tool.name
      {
        inherit (tool) pname version meta;
        passthru.unwrapped = tool;
      }
      ''
        mkdir "$out"
        ln -s ${tool}/bin "$out/bin"
      '';

  compilerToolsFor =
    compiler:
    let
      compilerPackages = compilerPackagesFor compiler;
    in
    lib.genAttrs compilerToolNames (
      name:
      if builtins.hasAttr name compilerPackages then
        (if name == "haskell-language-server" then withoutPropagatedGhc else lib.id) (
          builtins.getAttr name compilerPackages
        )
      else
        throw "penanceProject: compiler `${compiler}` does not provide developer tool `${name}`"
    );

  sanitizeName = value: lib.replaceStrings [ ":" "/" " " ] [ "-" "-" "-" ] value;

  dependencyPackageName = dependency: builtins.head (lib.splitString " " dependency);

  componentDependencyNames = component: map dependencyPackageName (component.dependencies or [ ]);

  modulePath =
    moduleName:
    if lib.hasSuffix ".hs" moduleName || lib.hasSuffix ".lhs" moduleName then
      moduleName
    else
      "${lib.replaceStrings [ "." ] [ "/" ] moduleName}.hs";

  normalizeSourceDir =
    dir:
    let
      noPrefix = lib.removePrefix "./" dir;
      noSuffix = lib.removeSuffix "/" noPrefix;
    in
    if noSuffix == "" then "." else noSuffix;

  componentForeignSourceFiles =
    component:
    (component.cSources or [ ]) ++ (component.includes or [ ]) ++ (component.installIncludes or [ ]);

  componentForeignSourceDirs =
    component: (component.includeDirs or [ ]) ++ (component.extraLibDirs or [ ]);

  # Whether `extra-source-files` or `data-files` pattern `pattern` names the file
  # or directory `rel`, or something below that directory.
  matchesFilePattern =
    pattern: rel: type:
    let
      wildcard = lib.replaceStrings [ "\\*\\*/" "\\*" ] [ "(.*/)?" "[^/]*" ] (lib.escapeRegex pattern);
      parts = lib.splitString "/" pattern;
      firstWildcard = lib.lists.findFirstIndex (lib.hasInfix "*") (lib.length parts - 1) parts;
      static = lib.concatStringsSep "/" (lib.take firstWildcard parts);
    in
    if type == "directory" then
      lib.hasPrefix "${rel}/" "${static}/"
      || (lib.hasInfix "**" pattern && (static == "" || lib.hasPrefix "${static}/" rel))
    else
      builtins.match wildcard rel != null;

  haskellSuffixes = [
    ".hs"
    ".lhs"
    ".hsig"
    ".hs-boot"
    ".lhs-boot"
    ".x"
    ".y"
    ".ly"
    ".hsc"
    ".chs"
  ];

  # The files of some components that are not modules, for module mode.
  componentOtherFiles =
    srcPath: pkg: components:
    componentSourceProjection srcPath pkg {
      name = "files";
      sourceDirs = lib.unique (lib.concatMap (component: component.sourceDirs or [ "." ]) components);
      includeDirs = lib.unique (lib.concatMap (component: component.includeDirs or [ ]) components);
      includes = lib.unique (lib.concatMap componentForeignSourceFiles components);
      extraFiles = lib.unique (lib.concatMap (component: component.extraFiles or [ ]) components);
      otherFilesOnly = true;
    };

  # What a package's setup script makes, or null for `build-type: Simple`:
  # `source` holds new and changed files of the package, `modules/COMPONENT` the
  # modules, and `flags/COMPONENT.*` the settings it chose. The script runs again
  # after any change to the package, but builds that use it only see its results.
  packageSetup =
    {
      hpkgs,
      externalContext,
      srcPath,
      pkg,
      packageBuilds,
      dependencyOptions,
    }:
    let
      packageRoot = if pkg.path == "." then srcPath else srcPath + "/${pkg.path}";
      setup = pkg.setup or null;
      inherit (dependencyOptions) buildInputs nativeBuildInputs;
      # The script reads the package description, so give it every file.
      source = builtins.path {
        path = packageRoot;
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
          componentBuilds = { };
          localDbAttr = "dbFull";
          inherit component;
        };
      scriptValues = flagValuesOf {
        name = "setup";
        externalDepends = setup.externalDepends or [ ];
      };
      # `configure` looks for the dependencies of all components.
      componentValues = map (
        component:
        flagValuesOf (
          component
          // {
            dependencies = builtins.filter (dependency: dependencyPackageName dependency != pkg.name) (
              component.dependencies or [ ]
            );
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
            lib.concatMap (component: component.externalExeDepends or [ ]) pkg.components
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
              ++ lib.optional (setup.flags or [ ] != [ ]) "--flags=${lib.concatStringsSep " " setup.flags}"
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
                ++ component.sourceDirs or [ "." ];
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
              { grep -vxFf ${
                pkgs.writeText "listed" (lib.concatLines (component.cSources or [ ]))
              } "$out/flags/${name}.c-sources" || true; } > ../extra
              mv ../extra "$out/flags/${name}.c-sources"
              # Builds only see files that the lock lists, and these.
              while IFS= read -r file; do
                test -f "$file" || file="dist/build/$file"
                install -D -m 644 "$file" "$out/source/''${file#dist/build/}"
              done < "$out/flags/${name}.c-sources"
              for directory in "$out/modules/${name}" ${
                lib.concatMapStringsSep " " (dir: ''"$out/source/"${lib.escapeShellArg dir}'') (
                  component.includeDirs or [ ]
                )
              }; do
                printf '"-I%s"\n' "$directory" >> "$out/flags/${name}.ghc"
                printf '"-optc-I%s"\n' "$directory" >> "$out/flags/${name}.cc"
              done
            ''
          ) pkg.components}
        '';

  # Directories to search for the modules that a preprocessor or Cabal makes. Each
  # comes from its own derivation, but c2hs modules can depend on each other.
  generatedSourceDirs =
    {
      hpkgs,
      externalContext,
      srcPath,
      pkg,
      component,
      buildInputs,
      # The package's `packageSetup`.
      setup ? null,
    }:
    let
      copyHeaders = ''
        cp -R ${headers}/. . && chmod -R u+w .
        ${lib.optionalString (setup != null) "cp -R ${setup}/source/. . && chmod -R u+w ."}
      '';
      packageRoot = if pkg.path == "." then srcPath else srcPath + "/${pkg.path}";
      label = "${pkg.name}:${component.name}";
      lockedTool =
        name:
        let
          units = builtins.filter (unitId: externalContext.unitsById.${unitId}.name == name) (
            component.externalExeDepends or [ ]
          );
        in
        if units == [ ] then
          throw "penanceProject: `${label}` has a module made by `${name}`; add `build-tool-depends: ${name}:${name}` and run `repent`"
        else
          "${externalContext.packages.${builtins.head units}}/bin/${name}";
      headers = componentOtherFiles srcPath pkg [ (component // { sourceDirs = [ ]; }) ];
      generated = component.generated or [ ];
      isC2hs = item: lib.hasSuffix ".chs" (item.source or "");
      c2hsModules = builtins.filter isC2hs generated;
      # The modules Cabal writes: `Paths_` and `PackageInfo_`.
      writeModule =
        {
          module,
          text,
          dataDir ? null,
          dataFiles ? [ ],
        }:
        let
          dataRoot = if dataDir == "" then packageRoot else packageRoot + "/${dataDir}";
          data =
            if dataFiles == [ ] then
              pkgs.emptyDirectory
            else
              builtins.path {
                path = dataRoot;
                name = "penance-${sanitizeName pkg.name}-data";
                filter =
                  path: type:
                  let
                    rel = lib.removePrefix "${toString dataRoot}/" (toString path);
                  in
                  builtins.any (pattern: matchesFilePattern pattern rel type) dataFiles;
              };
        in
        pkgs.writeTextDir (modulePath module) (
          if dataDir == null then text else lib.replaceStrings [ "@PENANCE_DATA_DIR@" ] [ "${data}" ] text
        );
      c2hsSources =
        pkgs.runCommand "penance-${sanitizeName pkg.name}-${sanitizeName component.name}-c2hs-source"
          (
            {
              nativeBuildInputs = [
                hpkgs.ghc
                pkgs.gnused
              ];
              inherit buildInputs;
            }
            // contentAddressedAttrs
          )
          ''
            ${copyHeaders}
            ${lib.concatMapStrings (item: ''
              install -D -m 644 ${
                builtins.path {
                  path = packageRoot + "/${item.source}";
                  name = baseNameOf item.source;
                }
              } ${lib.escapeShellArg item.source}
              mkdir -p "$out/$(dirname ${lib.escapeShellArg (modulePath item.module)})"
            '') c2hsModules}
            cc="$(ghc --info | sed -n 's/.*"C compiler command","\([^"]*\)".*/\1/p')"
            convert() {
              ${lockedTool "c2hs"} --cpp="$cc" --cppopts=-E ${
                lib.escapeShellArgs (
                  map (option: "--cppopts=${option}") (
                    map (dir: "-I${dir}") (component.includeDirs or [ ])
                    ++ map (input: "-I${lib.getDev input}/include") buildInputs
                    ++ component.ccOptions or [ ]
                  )
                )
              } --include="$out" --output-dir="$out" --output="$2" "$1"
            }
            # A module needs the .chi files of those it imports, so repeat until
            # all are done or none of the rest works.
            pending=(${
              lib.escapeShellArgs (map (item: "${item.source}:${modulePath item.module}") c2hsModules)
            })
            while [ "''${#pending[@]}" -gt 0 ]; do
              failed=()
              for item in "''${pending[@]}"; do
                convert "''${item%%:*}" "''${item#*:}" > "$TMPDIR/log" 2>&1 || {
                  failed+=("$item")
                  cp "$TMPDIR/log" "$TMPDIR/failure"
                }
              done
              if [ "''${#failed[@]}" = "''${#pending[@]}" ]; then
                cat "$TMPDIR/failure" >&2
                exit 1
              fi
              pending=("''${failed[@]}")
            done
            # Its header is only for C code; GHC finds the functions by linking.
            find "$out" -name '*.chs.h' -delete
          '';
      generate = item: if item ? text then writeModule item else preprocess item;
      preprocess =
        { module, source }:
        let
          output = lib.escapeShellArg (modulePath module);
          input = lib.escapeShellArg source;
          command =
            if lib.hasSuffix ".x" source then
              ''${lockedTool "alex"} -g -o "$out"/${output} ${input}''
            else if lib.hasSuffix ".y" source || lib.hasSuffix ".ly" source then
              ''${lockedTool "happy"} -agc -o "$out"/${output} ${input}''
            else if lib.hasSuffix ".hsc" source then
              ''
                ${copyHeaders}
                cc="$(ghc --info | sed -n 's/.*"C compiler command","\([^"]*\)".*/\1/p')"
                hsc2hs --cc="$cc" --ld="$cc" ${
                  lib.escapeShellArgs (
                    map (dir: "-I${dir}") (component.includeDirs or [ ])
                    ++ map (input: "-I${lib.getDev input}/include") buildInputs
                    ++ map (option: "--cflag=${option}") (component.ccOptions or [ ])
                    ++ builtins.filter (lib.hasPrefix "-D") (component.cppOptions or [ ])
                  )
                } -o "$out"/${output} ${input}''
            else
              throw "penanceProject: `${label}` has the module `${module}` made from `${source}`, which Penance cannot preprocess";
        in
        pkgs.runCommand "penance-${sanitizeName pkg.name}-${module}-source"
          (
            {
              nativeBuildInputs = [ hpkgs.ghc ];
              inherit buildInputs;
            }
            // contentAddressedAttrs
          )
          ''
            mkdir -p "$out/$(dirname ${output})"
            install -D -m 644 ${
              builtins.path {
                path = packageRoot + "/${source}";
                name = baseNameOf source;
              }
            } ${input}
            ${command}
          '';
    in
    map generate (builtins.filter (item: !isC2hs item) generated)
    ++ lib.optional (c2hsModules != [ ]) c2hsSources
    ++ lib.optional (setup != null) "${setup}/modules/${sanitizeName component.name}";

  componentSourceProjection =
    srcPath: pkg: component:
    let
      pkgRoot = if pkg.path == "." then srcPath else srcPath + "/${pkg.path}";
      rootString = toString pkgRoot;
      sourceDirs = map normalizeSourceDir (component.sourceDirs or [ "." ]);
      foreignDirs = map normalizeSourceDir (componentForeignSourceDirs component);
      foreignFiles = map normalizeSourceDir (componentForeignSourceFiles component);
      belongsToSourceDir =
        rel: dir: dir == "." || rel == dir || lib.hasPrefix "${dir}/" rel || lib.hasPrefix "${rel}/" dir;
      belongsToSourceFile = rel: file: rel == file || lib.hasPrefix "${rel}/" file;
    in
    builtins.path {
      path = pkgRoot;
      name = "penance-${sanitizeName pkg.name}-${sanitizeName component.name}-source";
      filter =
        path: type:
        let
          pathString = toString path;
          rel = if pathString == rootString then "" else lib.removePrefix "${rootString}/" pathString;
        in
        rel == ""
        || (
          builtins.any (pattern: matchesFilePattern pattern rel type) (component.extraFiles or [ ])
          || (
            !(
              component.otherFilesOnly or false
              && type != "directory"
              && builtins.any (suffix: lib.hasSuffix suffix rel) haskellSuffixes
            )
            && (
              builtins.any (belongsToSourceDir rel) (sourceDirs ++ foreignDirs)
              || builtins.any (belongsToSourceFile rel) foreignFiles
            )
          )
        );
    };

  componentHaskellForeignFlags =
    component:
    map (dir: "-I${dir}") (component.includeDirs or [ ])
    ++ lib.concatMap (header: [
      "-#include"
      header
    ]) (component.includes or [ ]);

  componentCCompileFlags =
    component:
    [ "-optc-fPIC" ]
    ++ map (dir: "-optc-I${dir}") (component.includeDirs or [ ])
    ++ map (option: "-optc${option}") (component.ccOptions or [ ]);

  resolveProjectedPath =
    projectedSource: value:
    if lib.hasPrefix "/" value then value else "${projectedSource}/${normalizeSourceDir value}";

  componentResolvedIncludeDirs =
    projectedSource: component:
    map (resolveProjectedPath projectedSource) (component.includeDirs or [ ]);

  componentResolvedExtraLibDirs =
    projectedSource: component:
    map (resolveProjectedPath projectedSource) (component.extraLibDirs or [ ]);

  componentResolvedFrameworkDirs =
    projectedSource: component:
    map (resolveProjectedPath projectedSource) (component.extraFrameworkDirs or [ ]);

  componentLinkFlags =
    projectedSource: component:
    map (dir: "-L${dir}") (componentResolvedExtraLibDirs projectedSource component)
    ++ map (name: "-l${name}") (component.extraLibs or [ ])
    ++ map (option: "-optl${option}") (component.ldOptions or [ ])
    ++ lib.concatMap (dir: [
      "-framework-path"
      dir
    ]) (componentResolvedFrameworkDirs projectedSource component)
    ++ lib.concatMap (framework: [
      "-framework"
      framework
    ]) (component.frameworks or [ ]);

  shellArrayLines =
    values:
    lib.concatMapStringsSep "\n" (value: "              ${lib.escapeShellArg (toString value)}") values;

  heredocLines = values: lib.concatStringsSep "\n" (map toString values);

  externalUnitsById =
    lock:
    builtins.listToAttrs (
      map (unit: {
        name = unit.unitId;
        value = unit;
      }) (lock.externalUnits or [ ])
    );

  externalClosureIdsFor =
    unitsById: rootIds:
    map (item: item.key) (
      builtins.genericClosure {
        startSet = map (unitId: {
          key = unitId;
          value =
            unitsById.${unitId}
              or (throw "penanceProject: local component references missing external unit `${unitId}`");
        }) rootIds;
        operator =
          item:
          map (unitId: {
            key = unitId;
            value =
              unitsById.${unitId}
                or (throw "penanceProject: external unit `${item.key}` references missing unit `${unitId}`");
          }) ((item.value.depends or [ ]) ++ (item.value.exeDepends or [ ]));
      }
    );

  isExternalMainLibraryUnit =
    unit:
    let
      component = unit.component or null;
    in
    # Cabal plan.json uses both null and "lib" for public main libraries.
    component == null || component == "lib";

  isExternalLibraryUnit =
    unit:
    let
      component = unit.component or null;
    in
    isExternalMainLibraryUnit unit || (builtins.isString component && lib.hasPrefix "lib:" component);

  buildExternalSlice =
    hpkgs: unit: package:
    let
      sliceName = "${sanitizeName unit.name}-${sanitizeName unit.version}-${unit.flagHash}";
      component = unit.component or null;
      registrationField =
        if isExternalMainLibraryUnit unit then
          "name"
        else if builtins.isString component && lib.hasPrefix "lib:" component then
          "lib-name"
        else
          throw "penanceProject: external unit `${unit.unitId}` is not a library component";
      registrationIdentity =
        if isExternalMainLibraryUnit unit then unit.name else lib.removePrefix "lib:" component;
    in
    pkgs.runCommand "penance-external-${sliceName}"
      (
        {
          nativeBuildInputs = [
            hpkgs.ghc
            pkgs.findutils
            pkgs.gnused
          ];
        }
        // contentAddressedAttrs
      )
      ''
        mkdir -p "$out/lib"
        ghc-pkg init "$out/lib/package.conf.d"

        find ${package}/lib -path '*/package.conf.d/*.conf' -type f -print \
          | while IFS= read -r candidate; do
              candidate_identity="$(
                sed -n 's/^${registrationField}:[[:space:]]*//p' "$candidate" \
                  | head -n 1
              )"
              if test "$candidate_identity" = ${lib.escapeShellArg registrationIdentity}; then
                printf '%s\n' "$candidate"
              fi
            done \
          | sort \
          > "$TMPDIR/confs"
        test "$(wc -l < "$TMPDIR/confs" | tr -d ' ')" = 1
        conf="$(cat "$TMPDIR/confs")"
        ghc-pkg --force --package-db "$out/lib/package.conf.d" register "$conf"
        ghc-pkg --package-db "$out/lib/package.conf.d" recache

        registration_name="$(sed -n 's/^name:[[:space:]]*//p' "$conf" | head -n 1)"
        test -n "$registration_name"
        ghc-pkg --package-db "$out/lib/package.conf.d" \
          field "$registration_name" id --simple-output > "$out/installed-id"
        test "$(wc -w < "$out/installed-id" | tr -d ' ')" = 1

        printf '%s\n' ${
          lib.escapeShellArg (
            builtins.toJSON {
              schema = "penance/external-unit/2";
              inherit (unit)
                unitId
                name
                version
                flags
                flagHash
                sdist
                ;
            }
          )
        } > "$out/metadata.json"
      '';

  # cabal2nix expressions take Haskell and native dependencies through one
  # argument scope, but names such as `zlib` and `libpq` exist in both package
  # sets. Haskell names win for the expression as a whole; only its native
  # dependency fields are resolved against nixpkgs first.
  callHackageExpression =
    hpkgs: namedDependencies: expression:
    let
      isNativeField =
        field:
        lib.any (suffix: lib.hasSuffix suffix field) [
          "SystemDepends"
          "PkgconfigDepends"
          "FrameworkDepends"
        ];
      nativeArguments = lib.callPackageWith (
        hpkgs // pkgs // { mkDerivation = arguments: arguments; }
      ) expression { };
      mkDerivation =
        arguments:
        hpkgs.mkDerivation (
          arguments
          // builtins.mapAttrs (field: _value: nativeArguments.${field}) (
            lib.filterAttrs (field: _value: isNativeField field) arguments
          )
        );
    in
    lib.callPackageWith (
      pkgs // hpkgs // namedDependencies // { inherit mkDerivation; }
    ) expression { };

  # The names of the packages that an expression's libraries and programs use.
  expressionDepends =
    expression:
    let
      names = lib.callPackageWith (
        builtins.mapAttrs (name: _optional: name) (builtins.functionArgs (import expression))
        // {
          inherit lib;
          mkDerivation = arguments: arguments;
        }
      ) expression { };
    in
    (names.libraryHaskellDepends or [ ]) ++ (names.executableHaskellDepends or [ ]);

  # Compiled by the project's own compiler from two files, so only a change to
  # the rewrite itself rebuilds relaxed packages.
  boundRelaxerFor =
    compiler:
    pkgs.runCommand "penance-relax-bounds"
      { nativeBuildInputs = [ (compilerPackagesFor compiler).ghc ]; }
      ''
        install -D ${../planner-bin/src/Penance/BoundRelaxation.hs} src/Penance/BoundRelaxation.hs
        mkdir -p "$out/bin" build
        ghc -isrc -outputdir build -package Cabal-syntax ${./tools/RelaxBounds.hs} -o "$out/bin/relax-bounds"
      '';

  # GHC reads only interfaces of its own version, so the compiler that writes them
  # also compiles this. As above, it runs on the building machine.
  ifaceCanonicalizerFor =
    compiler:
    pkgs.runCommand "penance-iface-canon"
      { nativeBuildInputs = [ (compilerPackagesFor compiler).ghc ]; }
      ''
        mkdir -p "$out/bin" build
        ghc -O1 -outputdir build -package ghc -package directory \
          ${../planner-bin/src/IfaceCanonMain.hs} -o "$out/bin/penance-iface-canon"
      '';

  # Drop just the upper bounds the lock lists for this unit.
  relaxBoundsCommand =
    compiler: unit:
    let
      arguments = lib.concatMap (
        bound:
        lib.concatMap (range: [
          bound.dependency
          range.original
        ]) bound.ranges
      ) unit.relaxedBounds;
    in
    ''
      ${boundRelaxerFor compiler}/bin/relax-bounds ${
        lib.escapeShellArgs (
          [
            unit.unitId
            "${unit.name}.cabal"
          ]
          ++ arguments
        )
      }
    '';

  # `overrides` may change a package's `.cabal` file, and so its dependencies.
  # `repent` solves with the changed file, and the lock records its hash.
  # Copied after the steps of Nixpkgs, such as a Hackage revision, and before
  # those of an override.
  rememberCabalFile = name: ''
    cp ${name}.cabal "$NIX_BUILD_TOP/penance-before.cabal"
  '';

  # Refuse a `.cabal` file that is not the one the lock was solved with.
  checkCabalFile =
    unit:
    let
      expected =
        unit.patchedCabalSha256
          or ''$(sha256sum < "$NIX_BUILD_TOP/penance-before.cabal" | cut -d ' ' -f 1)'';
    in
    ''
      if [ "$(sha256sum < ${unit.name}.cabal | cut -d ' ' -f 1)" != "${expected}" ]; then
        echo "penance: \`overrides\` changed ${unit.name}.cabal since the last solve; run \`repent\`" >&2
        exit 1
      fi
    '';

  # What `repent` needs to solve with the project's overrides: each changed
  # `.cabal` file, without building any dependency. Reads the lock as it is, so
  # that a stale one can be solved again.
  patchedPackagesFor =
    hpkgs: hackageNix: rawLock: overrides:
    let
      changesSource = definition: definition ? src || builtins.isFunction (definition.package or null);
      entryFor =
        name: definition:
        let
          units = builtins.filter (unit: unit.source == "hackage" && unit.name == name) (
            if rawLock == null then [ ] else rawLock.externalUnits
          );
          versions = lib.unique (map (unit: unit.version) units);
          version =
            definition.version or (
              if builtins.length versions == 1 then
                builtins.head versions
              else
                throw "penanceProject: `overrides.${name}` needs a `version`, because the lock has ${
                  if versions == [ ] then "no such package" else lib.concatStringsSep " and " versions
                }"
            );
          unit = lib.findFirst (candidate: candidate.version == version) null units;
          source =
            definition.src or (
              if unit == null then
                throw "penanceProject: `overrides.${name}` needs a `src`, because the lock does not have version ${version}"
              else
                pkgs.fetchurl {
                  inherit (unit.sdist) url;
                  hash = unit.sdist.sha256;
                }
            );
          sdistSha256 =
            if unit != null then
              unit.sdist.sha256
            else if (source.outputHashMode or null) == "flat" then
              builtins.convertHash (
                {
                  hash = source.outputHash;
                  toHashFormat = "sri";
                }
                //
                  lib.optionalAttrs
                    (
                      !(builtins.elem (source.outputHashAlgo or null) [
                        null
                        ""
                      ])
                    )
                    {
                      hashAlgo = source.outputHashAlgo;
                    }
              )
            else
              throw "penanceProject: `overrides.${name}.src` must fetch the archive from Hackage until the lock has version ${version}";
          withoutDependencies =
            previous:
            builtins.mapAttrs (field: value: if lib.hasSuffix "Depends" field then [ ] else value) previous
            // {
              inherit version;
              src = source;
              doCheck = false;
              doHaddock = false;
              prePatch = (previous.prePatch or "") + "\n" + rememberCabalFile name;
            }
            // lib.optionalAttrs (definition ? src || unit == null) {
              revision = null;
              editedCabalFile = null;
            };
          base =
            if unit != null && hackageNix != null then
              callHackageExpression hpkgs { } (hackageNix + "/${unit.nixExpression}")
            else
              lib.callPackageWith hpkgs (
                { mkDerivation }:
                mkDerivation {
                  pname = name;
                  inherit version;
                  src = source;
                  license = lib.licenses.bsd3;
                }
              ) { };
          previous = pkgs.haskell.lib.overrideCabal base withoutDependencies;
          changed =
            if builtins.isFunction (definition.package or null) then
              definition.package {
                inherit hpkgs pkgs previous;
                namedDependencies = { };
                unit = if unit == null then { inherit name version; } else unit;
              }
            else
              previous;
          cabalFile = changed.overrideAttrs (old: {
            name = "penance-patched-cabal-${name}-${version}";
            outputs = [ "out" ];
            buildInputs = [ ];
            propagatedBuildInputs = [ ];
            phases = [
              "unpackPhase"
              "patchPhase"
              "installPhase"
            ];
            # An override's own commands may not end in a newline.
            postPatch =
              (old.postPatch or "")
              + "\n"
              + ''
                mkdir "$NIX_BUILD_TOP/penance-cabal"
                cp ${name}.cabal "$NIX_BUILD_TOP/penance-cabal/patched"
              '';
            installPhase = ''
              mkdir "$out"
              cp "$NIX_BUILD_TOP/penance-cabal/patched" "$out/patched.cabal"
              cp "$NIX_BUILD_TOP/penance-before.cabal" "$out/before.cabal"
            '';
            __contentAddressed = true;
          });
        in
        {
          inherit
            name
            version
            sdistSha256
            cabalFile
            ;
          newSource = definition ? src;
        };
      entries = lib.mapAttrsToList entryFor (lib.filterAttrs (_name: changesSource) overrides);
    in
    pkgs.runCommand "penance-patched-packages"
      {
        __contentAddressed = true;
        nativeBuildInputs = [ pkgs.jq ];
      }
      ''
        mkdir -p "$out/cabal" "$out/repository" work
        add() {
          name="$1" version="$2" sdist="$3" files="$4" state=same
          if [ "$5" = 1 ] || ! cmp -s "$files/before.cabal" "$files/patched.cabal"; then
            state=changed
            install -m 644 "$files/patched.cabal" "$out/cabal/$name-$version.cabal"
            install -D -m 644 "$files/patched.cabal" "work/$name-$version/$name.cabal"
            tar --format=ustar --sort=name --mtime=@1 --owner=0 --group=0 --numeric-owner --mode=644 \
              -C work -cf - "$name-$version/$name.cabal" | gzip -n > "$out/repository/$name-$version.tar.gz"
          fi
          jq -n --arg name "$name" --arg version "$version" --arg sdistSha256 "$sdist" --arg cabalFile "$state" \
            '$ARGS.named' >> entries
        }
        touch entries
        ${lib.concatMapStrings (
          entry:
          "add ${
            lib.escapeShellArgs [
              entry.name
              entry.version
              entry.sdistSha256
              "${entry.cabalFile}"
              (if entry.newSource then "1" else "0")
            ]
          }\n"
        ) entries}
        jq -s . entries > "$out/patched.json"
      '';

  externalContextFor =
    hpkgs: packageDefinitions: hackageNix: lock:
    let
      unitsById = externalUnitsById lock;
      closureIdsById = builtins.mapAttrs (
        unitId: _unit: externalClosureIdsFor unitsById [ unitId ]
      ) unitsById;
      packages = lib.fix (
        self:
        builtins.mapAttrs (
          unitId: unit:
          if unit.source == "ghc-boot" then
            hpkgs.${unit.name}
              or (throw "penanceProject: compiler package set has no GHC boot package `${unit.name}`")
          else
            let
              packageDefinition = packageDefinitions.${unit.name} or { };
              dependencyIds = (unit.depends or [ ]) ++ (unit.exeDepends or [ ]);
              dependencyUnits = map (dependencyId: unitsById.${dependencyId}) dependencyIds;
              # cabal2nix functions consume package-named arguments, while the
              # lock may contain several component-qualified units with that
              # name. listToAttrs provides the deterministic package argument;
              # unit identity remains intact in the lock graph and slices.
              namedDependencies = builtins.listToAttrs (
                map (dependency: {
                  inherit (dependency) name;
                  value = self.${dependency.unitId};
                }) dependencyUnits
              );
              expression = if hackageNix == null then null else hackageNix + "/${unit.nixExpression}";
              lockedSdist = pkgs.fetchurl {
                inherit (unit.sdist) url;
                hash = unit.sdist.sha256;
              };
              packageSource = packageDefinition.src or lockedSdist;
              packageOverride = packageDefinition.package or null;
              # The project's own override keeps the package's build.
              changesSource =
                packageDefinition.fromProject or false
                && (packageDefinition ? src || builtins.isFunction packageOverride);
              siblingUnits = builtins.filter (
                other: other.source == "hackage" && other.name == unit.name && other.version == unit.version
              ) (builtins.attrValues unitsById);
              # The solver leaves out sublibraries and programs that nothing uses,
              # such as the benchmarks of `vector`. Building them would bring in packages that
              # are not locked, and with those a second build of some that are.
              onlyMainLibrary =
                builtins.all (other: other.component or null == "lib") siblingUnits
                && !(packageDefinition ? src)
                && builtins.any (name: !(namedDependencies ? ${name})) (expressionDepends expression);
              # Nixpkgs builds a package's components together. The lock knows the
              # dependencies of a changed `.cabal` file, the expression does not.
              solvedDependencies =
                let
                  isSibling =
                    other: other.name == unit.name && other.version == unit.version && other.source == "hackage";
                  siblings = builtins.filter isSibling (map (id: unitsById.${id}) closureIdsById.${unitId});
                  idsOf =
                    field:
                    builtins.filter (id: !isSibling unitsById.${id}) (
                      lib.unique (lib.concatMap (sibling: sibling.${field} or [ ]) siblings)
                    );
                in
                {
                  libraries = map (id: self.${id}) (idsOf "depends");
                  tools = map (id: self.${id}) (idsOf "exeDepends");
                };
              expressionPackage =
                if expression != null && builtins.pathExists expression then
                  callHackageExpression hpkgs namedDependencies expression
                else
                  throw "penanceProject: locked Hackage unit `${unitId}` needs `${toString expression}`";
              defaultPackage = pkgs.haskell.lib.dontHaddock (
                pkgs.haskell.lib.dontCheck (
                  pkgs.haskell.lib.overrideCabal expressionPackage (
                    previous:
                    {
                      src = packageSource;
                    }
                    // lib.optionalAttrs onlyMainLibrary {
                      configureFlags = (previous.configureFlags or [ ]) ++ [ "lib:${unit.name}" ];
                      libraryHaskellDepends = solvedDependencies.libraries;
                      executableHaskellDepends = [ ];
                    }
                    // lib.optionalAttrs changesSource {
                      prePatch = (previous.prePatch or "") + "\n" + rememberCabalFile unit.name;
                    }
                    // lib.optionalAttrs (changesSource && packageDefinition ? src) {
                      revision = null;
                      editedCabalFile = null;
                    }
                    // lib.optionalAttrs (changesSource && unit ? patchedCabalSha256) {
                      libraryHaskellDepends = solvedDependencies.libraries;
                      libraryToolDepends = lib.unique ((previous.libraryToolDepends or [ ]) ++ solvedDependencies.tools);
                    }
                    // lib.optionalAttrs (unit ? relaxedBounds && !changesSource) {
                      postPatch = (previous.postPatch or "") + relaxBoundsCommand lock.compiler unit;
                    }
                  )
                )
              );
              componentOverride = packageDefinition.components.library or null;
              package =
                if packageOverride != null then
                  if builtins.isFunction packageOverride then
                    packageOverride {
                      inherit
                        hpkgs
                        namedDependencies
                        pkgs
                        unit
                        ;
                      previous = defaultPackage;
                    }
                  else
                    packageOverride
                else if componentOverride != null then
                  componentOverride
                else
                  defaultPackage;
            in
            lib.throwIf
              (
                packageDefinition.fromProject or false
                && (
                  packageDefinition.version or unit.version != unit.version
                  || (packageDefinition ? src && !(unit ? patchedCabalSha256))
                )
              )
              "penanceProject: `overrides.${unit.name}` changed since the last solve; run `repent`"
              lib.throwIf
              (unit ? patchedCabalSha256 && !changesSource)
              "penanceProject: the lock was solved with an override of `${unit.name}` that is gone; run `repent`"
              package.overrideAttrs
              (
                previous:
                {
                  __contentAddressed = true;
                }
                // lib.optionalAttrs changesSource {
                  postPatch =
                    (previous.postPatch or "")
                    + "\n"
                    + checkCabalFile unit
                    + lib.optionalString (unit ? relaxedBounds) (relaxBoundsCommand lock.compiler unit);
                }
              )
        ) unitsById
      );
      slices = builtins.mapAttrs (
        unitId: unit:
        if unit.source == "hackage" && isExternalLibraryUnit unit then
          let
            # Nixpkgs builds all libraries from a package together, so a main
            # library and its internal sublibraries must be sliced from the
            # same package derivation or their installed unit IDs will not
            # agree. Prefer the main library whose unit closure owns this
            # component; packages without a main library fall back to the
            # component's own derivation.
            owner = lib.findFirst (
              candidate:
              candidate.source == "hackage"
              && isExternalMainLibraryUnit candidate
              && candidate.name == unit.name
              && candidate.version == unit.version
              && candidate.flagHash == unit.flagHash
              && builtins.elem unitId closureIdsById.${candidate.unitId}
            ) null (builtins.attrValues unitsById);
            packageUnitId = if owner == null then unitId else owner.unitId;
          in
          buildExternalSlice hpkgs unit packages.${packageUnitId}
        else
          null
      ) unitsById;
    in
    {
      inherit
        unitsById
        closureIdsById
        packages
        slices
        ;
    };

  localPackagesByName =
    lock:
    builtins.listToAttrs (
      map (package: {
        inherit (package) name;
        value = package;
      }) (lock.packages or [ ])
    );

  localPackageClosure =
    lock: rootPackage:
    let
      packages = localPackagesByName lock;
    in
    builtins.genericClosure {
      startSet = [
        {
          key = rootPackage.name;
          value = rootPackage;
        }
      ];
      operator =
        item:
        map
          (name: {
            key = name;
            value = packages.${name};
          })
          (
            builtins.filter (name: builtins.hasAttr name packages) (
              lib.unique (lib.concatMap componentDependencyNames (item.value.components or [ ]))
            )
          );
    };

  shellProjectionFromLock =
    externalContext: lock: rootPackage:
    let
      localPackages =
        if rootPackage == null then
          lock.packages or [ ]
        else
          map (item: item.value) (localPackageClosure lock rootPackage);
      directExternalIds = lib.unique (
        lib.concatMap (
          package:
          lib.concatMap (
            component: (component.externalDepends or [ ]) ++ (component.externalExeDepends or [ ])
          ) (package.components or [ ])
        ) localPackages
      );
      externalUnitIds = externalClosureIdsFor externalContext.unitsById directExternalIds;
      hackageUnitIds = builtins.filter (
        unitId: externalContext.unitsById.${unitId}.source == "hackage"
      ) externalUnitIds;
      externalPackages = map (unitId: externalContext.unitsById.${unitId}.name) hackageUnitIds;
    in
    {
      inherit
        externalPackages
        externalUnitIds
        hackageUnitIds
        ;
      localPackages = map (package: package.name) localPackages;
    };

  devShellFromLock =
    hpkgs: externalContext: includeRepent: packageSet: dependencyOptions: solver: lock: rootPackage:
    let
      projection = shellProjectionFromLock externalContext lock rootPackage;
      inherit (dependencyOptions)
        buildInputs
        nativeBuildInputs
        runtimeEnvironment
        runtimeInputs
        ;
      ghc = hpkgs.ghcWithPackages (
        _packages: map (unitId: externalContext.packages.${unitId}) projection.hackageUnitIds
      );
    in
    pkgs.mkShell (
      {
        packages = [
          ghc
          pkgs.cabal-install
        ]
        ++ lib.optional (includeRepent && repent != null) repent
        ++ nativeBuildInputs
        ++ runtimeInputs;
        inherit buildInputs;
        PENANCE_LOCK_SCHEMA = lock.schema;
        PENANCE_LOCK_PACKAGES = lib.concatStringsSep " " projection.externalPackages;
        PENANCE_LOCK_UNITS = lib.concatStringsSep " " projection.externalUnitIds;
        PENANCE_LOCAL_PACKAGES = lib.concatStringsSep " " projection.localPackages;
        # The next solve follows the project arguments, not the current lock;
        # otherwise `repent` could never move to a new compiler or index state.
        PENANCE_COMPILER = solver.compiler;
        PENANCE_GHC_PKG = "${(compilerPackagesFor solver.compiler).ghc}/bin/ghc-pkg";
        PENANCE_INDEX_STATE = solver.indexState;
        passthru = {
          penanceGhc = ghc;
          penanceProjection = projection;
        };
      }
      // solver.patched
      // lib.optionalAttrs (packageSet != null) {
        PENANCE_PACKAGE_SET = toString packageSet.__penance.source;
      }
      // lib.optionalAttrs (rootPackage != null) {
        PENANCE_PACKAGE = rootPackage.name;
        PENANCE_PACKAGE_PATH = rootPackage.path;
        PENANCE_CABAL_TARGET = rootPackage.name;
      }
      // runtimeEnvironment
    );

  packageDevShellsFromLock =
    hpkgs: externalContext: includeRepent: packageSet: dependencyOptions: solver: lock:
    builtins.listToAttrs (
      map (package: {
        inherit (package) name;
        value =
          devShellFromLock hpkgs externalContext includeRepent packageSet dependencyOptions solver lock
            package;
      }) (lock.packages or [ ])
    );

  # A foreign library contains the Haskell code it uses if it is `standalone`, and
  # else loads the shared Haskell libraries, as Cabal does.
  linksDynamically =
    component: component.kind == "foreign-library" && !component.foreignLibrary.standalone;

  # The file, its `soname`, and the name that `-l` finds, as Cabal has them.
  foreignLibraryNames =
    component:
    let
      name = "lib${lib.removePrefix "flib:" component.name}";
      inherit (component.foreignLibrary) version;
      versioned =
        numbers:
        if pkgs.stdenv.hostPlatform.isDarwin then
          "${lib.concatStringsSep "." ([ name ] ++ numbers)}.dylib"
        else
          lib.concatStringsSep "." (
            [
              name
              "so"
            ]
            ++ numbers
          );
    in
    {
      file = versioned version;
      soname = versioned (lib.take 1 version);
      link = versioned [ ];
    };

  componentBinName =
    component:
    if lib.hasPrefix "exe:" component.name then
      lib.removePrefix "exe:" component.name
    else if lib.hasPrefix "test:" component.name then
      lib.removePrefix "test:" component.name
    else if lib.hasPrefix "bench:" component.name then
      lib.removePrefix "bench:" component.name
    else
      sanitizeName component.name;

  stdDevGhcOptions = [
    "-O0"
    "-fomit-interface-pragmas"
    "-fignore-interface-pragmas"
    "-fhide-source-paths"
    "-fdiagnostics-color=never"
  ];

  componentNeedsFullDb = component: component.needsFullDb;

  # Locks written before `defaultLanguage` existed keep GHC's own default.
  componentExtensionFlags =
    component:
    lib.optional (component ? defaultLanguage) "-X${component.defaultLanguage}"
    ++ map (extension: "-X${extension}") (component.defaultExtensions or [ ]);

  componentCabalGhcOptions =
    component:
    map (option: "-optP${option}") (component.cppOptions or [ ]) ++ (component.ghcOptions or [ ]);

  # Local libraries with all the local libraries they use.
  libraryClosure =
    builds:
    let
      item = build: {
        key = build.unitId;
        inherit build;
      };
    in
    map (entry: entry.build) (
      builtins.genericClosure {
        startSet = map item builds;
        operator = entry: map item entry.build.directLibraries;
      }
    );

  # The part of a `-package-id` argument that selects and renames modules.
  moduleRenaming =
    modules:
    " (${
       lib.concatMapStringsSep ", " (
         rename: if rename.module == rename.as then rename.as else "${rename.module} as ${rename.as}"
       ) modules
     })";

  # Local units a component needs besides the main libraries of its packages:
  # sublibraries, and Backpack instantiations of indefinite libraries.
  # Only instantiations without open holes are units of their own.
  componentUnitBuilds =
    { component, packageBuilds }:
    let
      renames = builtins.listToAttrs (
        map (mixin: {
          name = mixin.unitId;
          value = moduleRenaming mixin.modules;
        }) (builtins.filter (mixin: mixin ? modules) (component.mixins or [ ]))
      );
      sublibraryBuild =
        name:
        let
          parts = lib.splitString ":" name;
          package = builtins.head parts;
          sublibrary = lib.concatStringsSep ":" (builtins.tail parts);
        in
        if lib.length parts < 2 || !(builtins.hasAttr package packageBuilds) then
          null
        else
          packageBuilds.${package}.components."lib:${sublibrary}"
            or (throw "penanceProject: unsupported local dependency `${name}`");
      sublibraries = builtins.filter (build: build != null && !build.indefinite) (
        map sublibraryBuild (componentDependencyNames component)
      );
    in
    map (build: {
      inherit build;
      flag = "${build.unitId}${renames.${build.unitId} or ""}";
    }) sublibraries
    ++ map (instantiation: {
      build =
        packageBuilds.${instantiation.package}.components.${instantiation.component}.instantiate
          instantiation;
      flag =
        instantiation.unitId
        + lib.optionalString (instantiation ? modules) (moduleRenaming instantiation.modules);
    }) (builtins.filter (instantiation: instantiation ? unitId) (component.instantiations or [ ]));

  # Includes of an indefinite library that still have holes.
  openIncludes =
    component:
    builtins.filter (instantiation: !(instantiation ? unitId)) (component.instantiations or [ ]);

  # Signatures that users of a component fill, its own and inherited ones.
  componentHoles = component: component.holes or component.signatures or [ ];

  # Text, for use inside double quotes in a shell, that names what fills a hole.
  # Installed ids of external libraries are only known to the build.
  holeProviderShell =
    { externalContext, packageBuilds }@context:
    provider:
    if provider ? hole then
      "<${provider.hole}>"
    else if provider ? instantiation then
      "${instantiationShell context provider.instantiation}:${provider.module}"
    else if provider ? package then
      "${provider.unitId}:${provider.module}"
    else
      "$(${installedUnitId externalContext provider.unitId}):${provider.module}";

  instantiationShell =
    context: instantiation:
    instantiation.unitId or "${
      context.packageBuilds.${instantiation.package}.components.${instantiation.component}.unitId
    }[${
      lib.concatStringsSep "," (
        lib.mapAttrsToList (
          hole: provider: "${hole}=${holeProviderShell context provider}"
        ) instantiation.holes
      )
    }]";

  # Indefinite libraries are only usable through an instantiation.
  hasDefiniteLibrary = components: !(components.lib.indefinite or false);

  # Command that prints the id under which an external library is registered.
  installedUnitId =
    externalContext: unitId:
    let
      unit = externalContext.unitsById.${unitId};
    in
    if unit.source == "ghc-boot" then
      "ghc-pkg --global field ${lib.escapeShellArg unit.name} id --simple-output"
    else
      "cat ${externalContext.slices.${unitId}}/installed-id";

  externalDbFlag =
    externalContext: unitId:
    if externalContext.unitsById.${unitId}.source == "ghc-boot" then
      "--global"
    else
      "--package-db ${externalContext.slices.${unitId}}/lib/package.conf.d";

  componentFlagValues =
    {
      externalContext,
      pkg,
      component,
      componentBuilds,
      packageBuilds,
      localDbAttr,
      # Packages whose code splices run, or null when that is not declared. The
      # others provide only interfaces, which do not change with their code.
      spliceDepends ? null,
    }:
    let
      dependencyNames = componentDependencyNames component;
      dbAttrFor =
        name: if spliceDepends == null || builtins.elem name spliceDepends then localDbAttr else "dbIface";
      directExternalIds = component.externalDepends or [ ];
      directBootUnitIds = builtins.filter (
        unitId: externalContext.unitsById.${unitId}.source == "ghc-boot"
      ) directExternalIds;
      directHackageUnitIds = builtins.filter (
        unitId:
        let
          unit = externalContext.unitsById.${unitId};
        in
        unit.source == "hackage" && isExternalLibraryUnit unit
      ) directExternalIds;
      closureIds = externalClosureIdsFor externalContext.unitsById (
        directExternalIds
        ++ lib.concatMap (build: build.externalDepends) (
          libraryClosure (map (library: library.build) localLibraries)
        )
      );
      closureHackageUnitIds = builtins.filter (
        unitId:
        let
          unit = externalContext.unitsById.${unitId};
        in
        unit.source == "hackage" && isExternalLibraryUnit unit
      ) closureIds;
      localNames = builtins.filter (
        name:
        name != pkg.name
        && builtins.hasAttr name packageBuilds
        && hasDefiniteLibrary packageBuilds.${name}.components
      ) dependencyNames;
      hackageDbFlags = lib.concatMap (unitId: [
        "-package-db"
        "${externalContext.slices.${unitId}}/lib/package.conf.d"
      ]) closureHackageUnitIds;
      usesOwnLibrary =
        component.name != "lib"
        && builtins.elem pkg.name dependencyNames
        && hasDefiniteLibrary componentBuilds;
      unitBuilds = componentUnitBuilds { inherit component packageBuilds; };
      mixinsOf = unitId: builtins.filter (mixin: mixin.unitId == unitId) (component.mixins or [ ]);
      # A main library, under the names `mixins` gives its modules. Its
      # sublibraries share its name, so only the unit id is unambiguous.
      exposeLibrary = build: [
        "-package-id"
        (build.unitId + lib.concatMapStrings (mixin: moduleRenaming mixin.modules) (mixinsOf build.unitId))
      ];
      localLibraries =
        map (name: {
          build = packageBuilds.${name}.components.lib;
          db = dbAttrFor name;
          expose = exposeLibrary packageBuilds.${name}.components.lib;
        }) localNames
        ++ lib.optional usesOwnLibrary {
          build = componentBuilds.lib;
          db = dbAttrFor pkg.name;
          expose = exposeLibrary componentBuilds.lib;
        }
        ++ map (unit: {
          inherit (unit) build;
          db = localDbAttr;
          expose = [
            "-package-id"
            unit.flag
          ];
        }) unitBuilds;
      closureWith =
        db:
        libraryClosure (
          map (library: library.build) (builtins.filter (library: library.db == db) localLibraries)
        );
      withCode = closureWith "dbFull";
      codeUnitIds = lib.genAttrs (map (build: build.unitId) withCode) (_: true);
      withoutCode = builtins.filter (build: !(codeUnitIds ? ${build.unitId})) (closureWith "dbIface");
      localFlags =
        lib.concatMap (db: [
          "-package-db"
          "${db}/lib/package.conf.d"
        ]) localDbs
        ++ lib.concatMap (library: library.expose) localLibraries
        ++ map (directory: "-L${directory}") localDynamicLibraryDirs;
      includes = openIncludes component;
      indefiniteFlags =
        lib.concatMap
          (confDir: [
            "-package-db"
            confDir
          ])
          (
            lib.unique (
              lib.concatMap (
                include: packageBuilds.${include.package}.components.${include.component}.indefiniteConfDirs
              ) includes
            )
          );
      localDbs = map (build: build.dbIface) withoutCode ++ map (build: build.dbFull) withCode;
      localDynamicLibraryDirs = map (build: "${build.dbFull}/lib") withCode;
      # Appends the flags that expose external libraries to `package_flags`. GHC
      # packages are looked up, since their unit ids depend on the compiler.
      packageFlagsShell =
        lib.concatMapStrings (
          unitId:
          let
            includes = mixinsOf unitId;
            expose =
              include:
              if include ? modules then
                ''
                  package_flags+=("-package-id" "$package_id"${lib.escapeShellArg (moduleRenaming include.modules)})
                ''
              else if include.hiding == [ ] then
                ''
                  package_flags+=("-package-id" "$package_id")
                ''
              else
                ''
                  visible_modules="$(ghc-pkg ${externalDbFlag externalContext unitId} field --ipid "$package_id" exposed-modules --simple-output \
                    | sed 's/ from [^,]*//g' \
                    | tr ', ' '\n\n' | sed '/^$/d' | grep -Fxv ${
                      lib.concatMapStringsSep " " (module: "-e ${lib.escapeShellArg module}") include.hiding
                    } | paste -sd, || true)"
                  package_flags+=("-package-id" "$package_id ($visible_modules)")
                '';
          in
          ''
            package_id="$(${installedUnitId externalContext unitId})"
            test "$(printf '%s\n' "$package_id" | wc -w | tr -d ' ')" = 1
          ''
          + lib.concatMapStrings expose (if includes == [ ] then [ { hiding = [ ]; } ] else includes)
        ) (directBootUnitIds ++ directHackageUnitIds)
        + lib.concatMapStrings (include: ''
          package_flags+=("-package-id" "${
            instantiationShell { inherit externalContext packageBuilds; } include
          }"${lib.optionalString (include ? modules) (lib.escapeShellArg (moduleRenaming include.modules))})
        '') includes;
    in
    {
      flags = [
        "-hide-all-packages"
        "-no-user-package-db"
      ]
      ++ hackageDbFlags
      ++ localFlags
      ++ indefiniteFlags;
      inherit
        closureHackageUnitIds
        directBootUnitIds
        directHackageUnitIds
        localDbs
        localDynamicLibraryDirs
        packageFlagsShell
        ;
    };

  # The packages whose libraries need a dynamic version, as an attribute set. It
  # takes a second copy of every object, and only splices use it, in one of two
  # ways: they load the library, or GHC compiles for them with `-dynamic-too`,
  # which reads the dynamic interfaces of all that a module imports.
  dynamicPackages =
    lock:
    let
      packages = builtins.listToAttrs (map (pkg: lib.nameValuePair pkg.name pkg) lock.packages);
      components = lib.concatMap (pkg: pkg.components or [ ]) lock.packages;
      localPackages =
        dependencies:
        builtins.filter (name: packages ? ${name}) (
          map (dependency: builtins.head (lib.splitString ":" dependency)) dependencies
        );
      usedBy =
        pkg: component:
        let
          names = componentDependencyNames component;
        in
        # Cabal compiles the package for its setup script, with `-dynamic-too`.
        if pkg ? setup || linksDynamically component then
          localPackages names
        else if !(componentNeedsFullDb component) then
          [ ]
        else if component.spliceDepends or null == null then
          localPackages names
        else
          # Splices can always run sublibraries.
          localPackages (component.spliceDepends ++ builtins.filter (lib.hasInfix ":") names);
      item = key: { inherit key; };
      usesBackpack = builtins.any (
        component: component.instantiations or [ ] != [ ] || componentHoles component != [ ]
      ) components;
    in
    # What fills a signature is not among the dependencies.
    if usesBackpack then
      packages
    else
      builtins.listToAttrs (
        map ({ key }: lib.nameValuePair key true) (
          builtins.genericClosure {
            startSet = map item (
              lib.concatMap (pkg: lib.concatMap (usedBy pkg) (pkg.components or [ ])) lock.packages
            );
            operator =
              { key }:
              map item (
                lib.concatMap (component: localPackages (componentDependencyNames component)) (
                  builtins.filter (component: component.kind == "library") (packages.${key}.components or [ ])
                )
              );
          }
        )
      );

  # Runs `command`, and explains a splice that could not load a library.
  explainSplices =
    component: command:
    if !(componentNeedsFullDb component) || component.spliceDepends or null == null then
      command
    else
      ''
        ${command} 2>&1 | tee ../compile.log || {
          if grep -qE "undefined symbol|unknown symbol|find the following symbol|could not be loaded|load(ing)? .*\.(so|dylib|a)|dynamic library" ../compile.log; then
            echo ${lib.escapeShellArg "penanceProject: if a splice in ${component.name} runs code of a local package other than [${lib.concatStringsSep " " component.spliceDepends}], name every such package in `x-splice-depends`"} >&2
          fi
          exit 1
        }'';

  # Shell that seeds `../build` from an earlier build of the same component, and
  # the derivation attributes it needs. Both are empty when that is not possible.
  seedObjectsFor =
    {
      hpkgs,
      externalContext,
      component,
      previous,
      flagValues,
      dependencyOptions,
      ghcOptions,
      modules,
    }:
    let
      earlier = previous.seed or null;
      # GHC does not record what these ran; see seed-objects.sh.
      unrecorded =
        option: option == "-F" || lib.hasPrefix "-pgm" option || lib.hasPrefix "-fplugin" option;
      usable =
        earlier != null
        && earlier.unitId == component.unitId
        && earlier.ghc == hpkgs.ghc
        && componentHoles component == [ ]
        && !(builtins.any unrecorded ghcOptions);
      inputs = [
        hpkgs.ghc
      ]
      ++ map (unitId: externalContext.slices.${unitId}) flagValues.closureHackageUnitIds
      ++ flagValues.localDbs
      ++ lib.concatMap (input: [
        (lib.getDev input)
        (lib.getLib input)
      ]) (dependencyOptions.buildInputs ++ dependencyOptions.nativeBuildInputs);
      modulePaths = lib.concatMapStrings (
        module: "${lib.replaceStrings [ "." ] [ "/" ] module}\n"
      ) modules;
    in
    if usable then
      {
        attrs.seedInputs = lib.concatMapStringsSep "\n" toString inputs;
        script = "bash ${./tools/seed-objects.sh} ${earlier.objects} ${earlier.source} ../build ${builtins.storeDir} ${
          if modules == null then "../modules" else pkgs.writeText "penance-modules" modulePaths
        }\n";
      }
    else
      {
        attrs = { };
        script = "";
      };

  buildLocalLibrary = import ./component-builder.nix {
    inherit
      buildLocalLibrary
      lib
      pkgs
      ifaceCanonicalizerFor
      modulePath
      componentDependencyNames
      componentFlagValues
      componentUnitBuilds
      hasDefiniteLibrary
      componentHoles
      generatedSourceDirs
      holeProviderShell
      installedUnitId
      openIncludes
      stdDevGhcOptions
      parallelMakeFlags
      seedObjectsFor
      explainSplices
      componentSourceProjection
      shellArrayLines
      heredocLines
      libraryClosure
      contentAddressedAttrs
      componentExtensionFlags
      componentCabalGhcOptions
      componentNeedsFullDb
      componentHaskellForeignFlags
      componentCCompileFlags
      componentLinkFlags
      componentResolvedIncludeDirs
      componentResolvedExtraLibDirs
      componentResolvedFrameworkDirs
      packageSetup
      sanitizeName
      ;
  };

  buildModuleProgram = import ./module-builder.nix {
    inherit
      lib
      pkgs
      penancePlanner
      ifaceCanonicalizerFor
      stdDevGhcOptions
      sanitizeName
      shellArrayLines
      componentFlagValues
      componentExtensionFlags
      componentCabalGhcOptions
      componentDependencyNames
      componentHaskellForeignFlags
      componentHoles
      componentOtherFiles
      componentSourceProjection
      componentCCompileFlags
      componentLinkFlags
      contentAddressedAttrs
      packageSetup
      generatedSourceDirs
      runtimeWrapperArgsFor
      ;
  };

  # Arguments for `wrapProgram`.
  runtimeWrapperArgsFor =
    { runtimeInputs, runtimeEnvironment, ... }:
    lib.optionals (runtimeInputs != [ ]) [
      "--prefix"
      "PATH"
      ":"
      (lib.makeBinPath runtimeInputs)
    ]
    ++ lib.concatMap (name: [
      "--set-default"
      name
      (toString runtimeEnvironment.${name})
    ]) (builtins.attrNames runtimeEnvironment);

  buildLocalProgram =
    {
      hpkgs,
      srcPath,
      lock,
      ghcOptions,
      runExecutables,
      pkg,
      component,
      componentBuilds,
      packageBuilds,
      externalContext,
      dependencyOptions,
      previous ? null,
      keepObjects ? false,
      ...
    }:
    let
      inherit (dependencyOptions)
        buildInputs
        nativeBuildInputs
        ;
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
      isForeignLibrary = component.kind == "foreign-library";
      # What GHC compiles, with everything these import.
      rootPaths = map modulePath (if isForeignLibrary then component.modules else [ component.main ]);
      dynamicObjects =
        if isForeignLibrary then linksDynamically component else pkgs.stdenv.hostPlatform.isDarwin;
      names = foreignLibraryNames component;
      binName = componentBinName component;
      projectedSource = componentSourceProjection srcPath pkg component;
      compileLocalDbAttr = if componentNeedsFullDb component then "dbFull" else "dbIface";
      compileFlagValues = componentFlagValues {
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
      compileFlags =
        compileFlagValues.flags
        ++ componentExtensionFlags component
        ++ componentHaskellForeignFlags component
        ++ map (input: "-I${lib.getDev input}/include") buildInputs
        ++ stdDevGhcOptions
        ++ componentCabalGhcOptions component
        ++ setupFlags "ghc"
        ++ ghcOptions
        ++ lib.optionals isForeignLibrary [
          "-fPIC"
          "-fexternal-dynamic-refs"
        ]
        ++ (
          if dynamicObjects then
            [ "-dynamic-too" ]
          else
            lib.optional (
              componentNeedsFullDb component && previous == null && !keepObjects
            ) "-fprefer-byte-code"
        );
      linkFlagValues = componentFlagValues {
        inherit
          externalContext
          pkg
          component
          componentBuilds
          packageBuilds
          ;
        localDbAttr = "dbFull";
      };
      linkFlags =
        linkFlagValues.flags
        ++ componentLinkFlags projectedSource component
        ++ setupFlags "ld"
        ++ lib.concatMap (input: [
          "-L${lib.getLib input}/lib"
          "-optl-Wl,-rpath,${lib.getLib input}/lib"
        ]) buildInputs
        ++ stdDevGhcOptions
        ++ componentCabalGhcOptions component
        ++ ghcOptions
        ++ lib.optional dynamicObjects "-dynamic"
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
      cSources = component.cSources or [ ];
      cCompileFlags =
        componentCCompileFlags component
        ++ map (input: "-optc-I${lib.getDev input}/include") buildInputs
        # The `_stub.h` files of `foreign export`.
        ++ [ "-optc-I../build" ]
        ++ setupFlags "cc";
      objectSuffix = if dynamicObjects then "*.dyn_o" else "*.o";
      packageName = "penance-${sanitizeName pkg.name}-${sanitizeName component.name}";
      runtimeWrapperArgs = runtimeWrapperArgsFor dependencyOptions;
      runtimeWrapperArgsShell = lib.concatMapStringsSep " " lib.escapeShellArg runtimeWrapperArgs;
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
      onlyMain =
        !isForeignLibrary && lib.all (module: module == component.main) (component.modules or [ ]);
      seed = seedObjectsFor {
        inherit
          hpkgs
          externalContext
          component
          dependencyOptions
          ;
        previous = if onlyMain then null else previous;
        flagValues = compileFlagValues;
        ghcOptions = componentCabalGhcOptions component ++ ghcOptions;
        # Written below: a module Main no longer needs must not be linked.
        modules = null;
      };
      # Writes the objects and their list to `$out`.
      compileScript = ''
                mkdir -p "$out/build" build foreign-build
                cp -R ${projectedSource} source
                chmod -R u+w source
                ${lib.optionalString (
                  setup != null
                ) "cp -R ${setup}/source/. source && chmod -R u+w source"}
                cd source

                common_flags=(
        ${shellArrayLines (
          compileFlags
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
        ${compileFlagValues.packageFlagsShell}
                common_flags+=("''${package_flags[@]}")
                dynamic_library_path=${lib.escapeShellArg (lib.concatStringsSep ":" compileFlagValues.localDynamicLibraryDirs)}
                export DYLD_LIBRARY_PATH="$dynamic_library_path''${DYLD_LIBRARY_PATH:+:$DYLD_LIBRARY_PATH}"
                export LD_LIBRARY_PATH="$dynamic_library_path''${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"

                root_sources=()
                for root in ${lib.escapeShellArgs rootPaths}; do
                  found=""
                  while IFS= read -r source_dir; do
                    for candidate in "$source_dir/$root" "$source_dir/''${root%.hs}.lhs"; do
                      if [ -f "$candidate" ]; then
                        found="$candidate"
                        break 2
                      fi
                    done
                  done <<'SOURCE_DIRS'
        ${heredocLines sourceDirs}
        SOURCE_DIRS
                  if [ -z "$found" ]; then
                    echo "penanceProject: no source found for $root" >&2
                    exit 1
                  fi
                  root_sources+=("$found")
                done

                ${
                  lib.optionalString (seed.script != "") ''
                    ghc -M -dep-suffix "" -dep-makefile ../modules.mk "''${common_flags[@]}" "''${root_sources[@]}"
                    sed -n 's#^\.\./build/\(.*\)\.o : .*#\1#p' ../modules.mk | sort -u > ../modules
                    ${seed.script}
                  ''
                }${explainSplices component ''ghc --make -no-link ${parallelMakeFlags} "''${common_flags[@]}" "''${root_sources[@]}"''}

                (cd ../build && find . \( -name '*.o' -o -name '*.dyn_o' -o -name '*.hi' -o -name '*.dyn_hi' \) -type f | sort | while IFS= read -r artifact; do
                  mkdir -p "$out/build/$(dirname "$artifact")"
                  cp "$artifact" "$out/build/$artifact"
                done)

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
                  if setup == null then
                    "<<'C_SOURCES'"
                  else
                    "< <(cat - ${setup}/flags/${sanitizeName component.name}.c-sources <<'C_SOURCES'"
                }
        ${heredocLines cSources}
        C_SOURCES
                ${lib.optionalString (setup != null) ")"}
                if [ "$c_source_index" -gt 0 ]; then
                  mkdir -p "$out/build/foreign"
                  cp ../foreign-build/*.o "$out/build/foreign/"
                fi

                {
                  find "$out/build" -name ${lib.escapeShellArg objectSuffix} -type f
                  find "$out/build/foreign" -name '*.o' -type f 2>/dev/null || true
                } | sort -u > "$out/objects"
                test -s "$out/objects"

                printf '%s\n' ${
                  lib.escapeShellArg (
                    builtins.toJSON {
                      schema = "penance/local-program-compile/1";
                      package = pkg.name;
                      inherit (pkg) version;
                      component = component.name;
                      inherit (component) kind;
                      lockSchema = lock.schema;
                      localDependencyDb = compileLocalDbAttr;
                      inherit (compileFlagValues) directHackageUnitIds;
                    }
                  )
                } > "$out/metadata.json"
      '';
      compileDrv = pkgs.runCommand "${packageName}-compile" (
        {
          nativeBuildInputs = [
            hpkgs.ghc
            pkgs.findutils
          ]
          ++ nativeBuildInputs;
          inherit buildInputs;
          passthru.localDependencyDb = compileLocalDbAttr;
        }
        // seed.attrs
        // contentAddressedAttrs
      ) compileScript;
      linkDrv =
        pkgs.runCommand packageName
          (
            {
              nativeBuildInputs = [
                hpkgs.ghc
              ]
              ++ nativeBuildInputs
              ++ lib.optional wrapped pkgs.makeWrapper;
              inherit buildInputs;
            }
            // contentAddressedAttrs
          )
          ''
                    mkdir -p "$out/${if isForeignLibrary then "lib" else "bin"}"

                    # GHC records these paths in the program, which would then keep the
                    # objects in its closure and depend on how they were built.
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
                    ln -s "$compiled" objects
                    object_args=()
                    while IFS= read -r object; do
                      test -n "$object" || continue
                      object_args+=("objects''${object#"$compiled"}")
                    done < "$compiled/objects"

                    link_flags=(
            ${shellArrayLines linkFlags}
                    )
                    package_flags=()
            ${linkFlagValues.packageFlagsShell}
                    link_flags+=("''${package_flags[@]}")

                    ghc "''${link_flags[@]}" "''${object_args[@]}" -o "$out/${
                      if isForeignLibrary then "lib/${names.file}" else "bin/${binName}"
                    }"
            ${lib.optionalString isForeignLibrary ''
              for link in ${names.soname} ${names.link}; do
                test -e "$out/lib/$link" || ln -s ${names.file} "$out/lib/$link"
              done
            ''}
            ${lib.optionalString wrapped ''
              wrapProgram "$out/bin/${binName}" ${runtimeWrapperArgsShell}
            ''}
            ${lib.optionalString (runExecutables && !isForeignLibrary) ''
              "$out/bin/${binName}" > "$out/${runField}.txt"
            ''}

                    printf '%s\n' ${
                      lib.escapeShellArg (
                        builtins.toJSON {
                          schema = "penance/local-program-link/1";
                          package = pkg.name;
                          inherit (pkg) version;
                          component = component.name;
                          inherit (component) kind;
                          lockSchema = lock.schema;
                          inherit (linkFlagValues) directHackageUnitIds;
                        }
                      )
                    } > "$out/metadata.json"
          '';
    in
    linkDrv
    // {
      compile = compileDrv;
      seed = {
        inherit (component) unitId;
        inherit (hpkgs) ghc;
        objects = "${compileDrv}/build";
        source = projectedSource;
      };
    };

  buildLocalComponent =
    args@{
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
      dynamicLibraries,
      previous ? null,
      keepObjects ? false,
      ...
    }:
    if component.kind == "library" then
      buildLocalLibrary {
        inherit
          hpkgs
          srcPath
          lock
          ghcOptions
          pkg
          component
          componentBuilds
          packageBuilds
          externalContext
          dependencyOptions
          previous
          keepObjects
          ;
        dynamic = dynamicLibraries ? ${pkg.name};
      }
    else if
      builtins.elem component.kind [
        "executable"
        "foreign-library"
        "test-suite"
        "benchmark"
      ]
    then
      buildLocalProgram args
    else
      throw "penanceProject: unsupported component kind `${component.kind}`";

  surfaceFromLock =
    lock:
    let
      packages = map (pkg: {
        package = pkg.name;
        inherit (pkg) version;
        components = map (component: {
          inherit (component) kind;
          component = component.name;
        }) (pkg.components or [ ]);
      }) (lock.packages or [ ]);
      modules = lib.concatMap (
        pkg:
        lib.concatMap (
          component:
          let
            listedModules = builtins.filter (module: module != (component.main or null)) (
              component.modules or [ ]
            );
            moduleNames = listedModules ++ lib.optional ((component.main or null) != null) "Main";
          in
          map (module: {
            package = pkg.name;
            component = component.name;
            inherit module;
          }) moduleNames
        ) (pkg.components or [ ])
      ) (lock.packages or [ ]);
    in
    pkgs.runCommand "penance-lock-surface" { } ''
      mkdir -p "$out/packages" "$out/modules"
      printf '%s\n' ${
        lib.escapeShellArg (
          builtins.toJSON {
            schema = "penance/package-graph/1";
            inherit packages;
          }
        )
      } > "$out/packages/package-graph.json"
      printf '%s\n' ${
        lib.escapeShellArg (
          builtins.toJSON {
            schema = "penance/module-graph/1";
            inherit modules;
          }
        )
      } > "$out/modules/module-graph.json"
    '';

  lockContextFor =
    compilerPackages: packageDefinitions: hackageNix: lock:
    let
      hpkgs =
        if compilerPackages != null then
          # Still rejects a lock for an unsupported compiler.
          builtins.seq (compilerAttrFor lock.compiler) compilerPackages
        else
          compilerPackagesFor lock.compiler;
      externalContext = externalContextFor hpkgs packageDefinitions hackageNix lock;
    in
    {
      inherit hpkgs externalContext;
    };

  packageAttrsFromLock =
    srcPath: lockContext: dependencyOptions: lock: ghcOptions: runExecutables:
    {
      base,
      keepObjects,
      splitPrograms,
    }:
    let
      inherit (lockContext) hpkgs externalContext;
      # An earlier build has objects but no bytecode, and module mode always
      # compiles with `-dynamic-too` for splices.
      dynamicLibraries =
        if
          keepObjects
          || base != null
          || (
            splitPrograms && builtins.any (pkg: builtins.any componentNeedsFullDb pkg.components) lock.packages
          )
        then
          builtins.listToAttrs (map (pkg: lib.nameValuePair pkg.name true) lock.packages)
        else
          dynamicPackages lock;
      packageBuilds = builtins.listToAttrs (
        map (
          pkg:
          let
            componentBuilds = builtins.listToAttrs (
              map (component: {
                inherit (component) name;
                value = buildLocalComponent {
                  inherit
                    hpkgs
                    srcPath
                    lock
                    ghcOptions
                    runExecutables
                    pkg
                    component
                    componentBuilds
                    packageBuilds
                    externalContext
                    dependencyOptions
                    dynamicLibraries
                    keepObjects
                    ;
                  previous =
                    if base == null then null else base.packages.${pkg.name}.components.${component.name} or null;
                };
              }) (pkg.components or [ ])
            );
            packageDefault =
              componentBuilds.lib or (componentBuilds."exe:${pkg.name}"
                or (pkgs.writeText "penance-${sanitizeName pkg.name}-components.json" (
                  builtins.toJSON {
                    inherit (pkg) name version;
                    components = builtins.attrNames componentBuilds;
                  }
                ))
              );
          in
          {
            inherit (pkg) name;
            value = packageDefault // {
              components = componentBuilds;
              externalPackages = externalContext.packages;
              externalUnits = externalContext.slices;
            };
          }
        ) (lock.packages or [ ])
      );
      componentChecks = builtins.listToAttrs (
        lib.concatMap (
          pkg:
          let
            components = packageBuilds.${pkg.name}.components;
          in
          map
            (component: {
              name = "${sanitizeName pkg.name}-${sanitizeName component.name}";
              value =
                pkgs.runCommand "penance-check-${sanitizeName pkg.name}-${sanitizeName component.name}" { }
                  ''
                    mkdir -p "$out"
                    ${components.${component.name}}/bin/${componentBinName component} > "$out/output.txt"
                  '';
            })
            (
              builtins.filter (component: component.kind == "test-suite" || component.kind == "benchmark") (
                pkg.components or [ ]
              )
            )
        ) (lock.packages or [ ])
      );
    in
    {
      packages = packageBuilds;
      checks = componentChecks;
      surface = surfaceFromLock lock;
    };

in
rec {
  inherit ifaceCanonicalizerFor lowerProject parallelMakeFlags;
  packageSet = packageSetFor;

  penanceProject =
    args@{
      # `src` is the caller-owned cache boundary. Every admitted file is
      # planner- and projection-relevant; filter before this call when needed.
      src,
      projectRoot ? ".",
      lockFile ? "penance.lock",
      compiler ? null,
      index-state ? null,
      mode ? "component",
      ghcOptions ? [ ],
      nativeBuildInputs ? [ ],
      buildInputs ? [ ],
      runtimeInputs ? [ ],
      runtimeEnvironment ? { },
      hackageNix ? null,
      packageSet ? null,
      runExecutables ? false,
      includeRepent ? false,
      lockOverride ? null,
      # Changes to Hackage packages by name, as in `packageSet`: `src`,
      # `package`, or `components.library`.
      overrides ? { },
      # Haskell package set to compile with instead of the one the lock names,
      # for example a cross compiler of the same version. Its `ghc` must provide
      # unprefixed `ghc` and `ghc-pkg` commands.
      compilerPackages ? null,
      # Arguments that differ for an earlier version of this project, at least
      # `src`. GHC then recompiles only the modules that changed since.
      incrementalFrom ? null,
      # Keep each library's objects, as `incrementalFrom` needs.
      keepObjects ? false,
    }:
    let
      incrementalBase =
        if incrementalFrom == null then
          null
        else if mode != "component" then
          throw "penanceProject: `incrementalFrom` needs component mode"
        else
          penanceProject (
            removeAttrs args [
              "incrementalFrom"
              "lockOverride"
            ]
            // incrementalFrom
            // {
              keepObjects = true;
            }
          );
      sourceRoot = src;
      srcPath = if projectRoot == "." then sourceRoot else sourceRoot + "/${projectRoot}";
      lockPath = if builtins.isPath lockFile then lockFile else srcPath + "/${lockFile}";
      hasLock = lockOverride != null || builtins.pathExists lockPath;
      loweredLock =
        if !hasLock then
          null
        else if lockOverride.schema or null == "penance/lowered-lock/2" then
          lockOverride
        else
          lowerProject {
            src = srcPath;
            lockText =
              if lockOverride != null then builtins.toJSON lockOverride else builtins.readFile lockPath;
          };
      lock =
        if loweredLock != null && packageSet != null then
          validatePackageSetLock packageSet loweredLock
        else if loweredLock != null && loweredLock ? packageSetHash then
          throw "penanceProject: lock references a package set but no `packageSet` was provided"
        else
          loweredLock;
      projectCompiler =
        if compiler != null then
          compiler
        else if lock != null then
          lock.compiler
        else
          throw "penanceProject: `compiler` is required when no penance.lock exists";
      projectIndexState =
        if index-state != null then
          index-state
        else if lock != null then
          lock.indexState
        else
          throw "penanceProject: `index-state` is required when no penance.lock exists";
      useLockComponents = mode == "component" && hasLock;
      useLockModules = mode == "module" && hasLock;
      effectiveHackageNix =
        if packageSet != null then
          if hackageNix != null && hackageNix != packageSet.__penance.hackageNix then
            throw "penanceProject: hackageNix conflicts with the selected package set"
          else
            packageSet.__penance.hackageNix
        else
          hackageNix;
      # These read the lock as text, not as a valid lock of this project, so that
      # `repent` runs when the lock is stale.
      rawLock =
        if !hasLock then
          null
        else if lockOverride != null then
          lockOverride
        else
          builtins.fromJSON (builtins.readFile lockPath);
      solverPackages = compilerPackagesFor (if compiler != null then compiler else rawLock.compiler);
      solverEnvironment = {
        PENANCE_COMPILER = if compiler != null then compiler else rawLock.compiler;
        PENANCE_GHC_PKG = "${solverPackages.ghc}/bin/ghc-pkg";
        PENANCE_INDEX_STATE = if index-state != null then index-state else rawLock.indexState;
      }
      // patchedEnvironment
      // lib.optionalAttrs (packageSet != null) {
        PENANCE_PACKAGE_SET = toString packageSet.__penance.source;
      };
      patchedEnvironment = lib.optionalAttrs (packageSet == null && overrides != { }) {
        PENANCE_PATCHED = "${patchedPackagesFor solverPackages hackageNix rawLock overrides}";
      };
      solve = pkgs.writeShellApplication {
        name = "repent";
        runtimeInputs = [ repent ] ++ nativeBuildInputs;
        runtimeEnv = solverEnvironment;
        text = ''
          exec repent "$@"
        '';
      };
      # The package set's overrides, and then the project's.
      packageDefinitions =
        let
          locked = map (unit: unit.name) (
            builtins.filter (unit: unit.source == "hackage") (lock.externalUnits or [ ])
          );
          unknown = lib.subtractLists locked (builtins.attrNames overrides);
          fromSet = if packageSet == null then { } else packageSet;
        in
        lib.throwIf (unknown != [ ])
          "penanceProject: `overrides` names packages that the lock does not have: ${lib.concatStringsSep ", " unknown}. For a new dependency, give its `version` and `src`, then run `repent`"
          (
            fromSet
            // builtins.mapAttrs (
              name: value:
              (fromSet.${name} or { }) // value // lib.optionalAttrs (packageSet == null) { fromProject = true; }
            ) overrides
          );
      lockContext =
        if hasLock then
          lockContextFor compilerPackages packageDefinitions effectiveHackageNix lock
        else
          null;
      dependencyOptions = {
        inherit
          buildInputs
          nativeBuildInputs
          runtimeEnvironment
          runtimeInputs
          ;
      };
      solver = {
        compiler = projectCompiler;
        indexState = projectIndexState;
        patched = patchedEnvironment;
      };
      lockBuild =
        if useLockComponents || useLockModules then
          packageAttrsFromLock srcPath lockContext dependencyOptions lock ghcOptions runExecutables {
            inherit keepObjects;
            base = incrementalBase;
            splitPrograms = useLockModules;
          }
        else
          null;
      # Module mode splits up programs, with their package's library. Other
      # libraries are built, and shared, as in component mode.
      modulePackages = builtins.listToAttrs (
        map (
          pkg:
          let
            components = builtins.listToAttrs (
              map (component: {
                inherit (component) name;
                value =
                  if component.main or null == null then
                    lockBuild.packages.${pkg.name}.components.${component.name}
                  else
                    buildModuleProgram {
                      inherit (lockContext) hpkgs externalContext;
                      packageBuilds = lockBuild.packages;
                      inherit
                        dependencyOptions
                        srcPath
                        lock
                        ghcOptions
                        runExecutables
                        pkg
                        component
                        ;
                    };
              }) pkg.components
            );
          in
          {
            inherit (pkg) name;
            value = {
              inherit components;
            };
          }
        ) lock.packages
      );
    in
    {
      compiler = projectCompiler;
      indexState = projectIndexState;
      packageSetHash = if packageSet == null then null else packageSet.__penance.hash;
      inherit projectRoot incrementalBase;
      tools = compilerToolsFor projectCompiler;
      packages =
        if useLockComponents then
          lockBuild.packages
        else if useLockModules then
          modulePackages
        else if hasLock then
          throw "penanceProject: unsupported mode `${mode}`; use `component` or `module`"
        else
          throw "penanceProject: no lock at ${toString lockPath}; run `repent` to create it";
      checks = lib.optionalAttrs useLockComponents lockBuild.checks;
      devShells =
        if useLockComponents then
          {
            default =
              devShellFromLock lockContext.hpkgs lockContext.externalContext includeRepent packageSet
                dependencyOptions
                solver
                lock
                null;
            packages =
              packageDevShellsFromLock lockContext.hpkgs lockContext.externalContext includeRepent packageSet
                dependencyOptions
                solver
                lock;
          }
        else if mode == "component" && !hasLock && includeRepent && repent != null then
          let
            hpkgs = compilerPackagesFor projectCompiler;
          in
          {
            # The first solve has no dependency projection or package shells yet.
            default = pkgs.mkShell (
              {
                packages = [
                  hpkgs.ghc
                  pkgs.cabal-install
                  repent
                ]
                ++ nativeBuildInputs
                ++ runtimeInputs;
                inherit buildInputs;
                PENANCE_COMPILER = projectCompiler;
                PENANCE_GHC_PKG = "${hpkgs.ghc}/bin/ghc-pkg";
                PENANCE_INDEX_STATE = projectIndexState;
              }
              // patchedEnvironment
              // lib.optionalAttrs (packageSet != null) {
                PENANCE_PACKAGE_SET = toString packageSet.__penance.source;
              }
              // runtimeEnvironment
            );
            packages = { };
          }
        else
          { };
      apps = lib.optionalAttrs (includeRepent && repent != null) {
        repent = {
          type = "app";
          program = "${solve}/bin/repent";
          meta.description = "Solve the project's dependencies again";
        };
      };
      surface =
        if useLockComponents then
          lockBuild.surface
        else
          throw "penanceProject: `surface` needs a lock and component mode";
      capabilities = {
        lockEvaluation = useLockComponents;
        dynamicDerivations = useLockModules;
      };
    };
}
