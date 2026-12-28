{
  lib,
  pkgs,
  plannerWasm ? ./planner.wasm,
  penancePlanner ? null,
  ifaceCanonicalizer ? null,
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

  # Each GHC series has its own interface format, and so its own canonicalizer.
  canonicalSeries = [
    "9.12"
    "9.14"
  ];

  # `-fobject-determinism` keeps parallel output identical at any core count.
  # Without it, symbol names depend on how the modules were scheduled.
  parallelMakeFlags = ''-fobject-determinism -j"$NIX_BUILD_CORES"'';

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

  compilerToolsFor =
    compiler:
    let
      compilerPackages = compilerPackagesFor compiler;
    in
    lib.genAttrs compilerToolNames (
      name:
      if builtins.hasAttr name compilerPackages then
        builtins.getAttr name compilerPackages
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
        || builtins.any (belongsToSourceDir rel) (sourceDirs ++ foreignDirs)
        || builtins.any (belongsToSourceFile rel) foreignFiles;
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

  externalContextFor =
    hpkgs: packageSet: hackageNix: lock:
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
              packageDefinition = if packageSet == null then { } else packageSet.${unit.name} or { };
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
                    // lib.optionalAttrs (unit ? relaxedBounds) {
                      postPatch = (previous.postPatch or "") + relaxBoundsCommand lock.compiler unit;
                    }
                  )
                )
              );
              packageOverride = packageDefinition.package or null;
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
            package.overrideAttrs (_previous: {
              __contentAddressed = true;
            })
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

  composePackageDb =
    hpkgs: name: confDirs:
    pkgs.runCommand name
      (
        {
          nativeBuildInputs = [
            hpkgs.ghc
            pkgs.findutils
          ];
        }
        // contentAddressedAttrs
      )
      ''
              mkdir -p "$out/lib"
              ghc-pkg init "$out/lib/package.conf.d"
              ghc-pkg --global list --simple-output --show-unit-ids \
                | tr ' ' '\n' > "$TMPDIR/global-units"

              while IFS= read -r conf_dir; do
                test -n "$conf_dir" || continue
                test -d "$conf_dir" || continue
                source_lib="$(dirname "$conf_dir")"
                for entry in "$source_lib"/*; do
                  name="$(basename "$entry")"
                  test "$name" != package.conf.d || continue
                  if [ ! -e "$out/lib/$name" ] && [ ! -L "$out/lib/$name" ]; then
                    ln -s "$entry" "$out/lib/$name"
                  fi
                done
                find -L "$conf_dir" -name '*.conf' -type f | sort | while IFS= read -r conf; do
                  unit_id="$(basename "$conf" .conf)"
                  target="$out/lib/package.conf.d/$unit_id.conf"
                  if [ -e "$target" ] || grep -Fxq -- "$unit_id" "$TMPDIR/global-units"; then
                    continue
                  fi
                  # Sources are registered databases, so one recache at the end
                  # replaces a ghc-pkg process and cache rewrite per unit.
                  cp "$conf" "$target"
                done
              done <<'CONF_DIRS'
        ${heredocLines confDirs}
        CONF_DIRS

              ghc-pkg --package-db "$out/lib/package.conf.d" recache
              ghc-pkg --global --package-db "$out/lib/package.conf.d" check
      '';

  # Local units a component needs besides the main libraries of its packages:
  # sublibraries, and Backpack instantiations of indefinite libraries.
  componentUnitBuilds =
    { component, packageBuilds }:
    let
      renames = builtins.listToAttrs (
        map (mixin: {
          name = mixin.unitId;
          value = " (${
             lib.concatMapStringsSep ", " (rename: "${rename.module} as ${rename.as}") mixin.modules
           })";
        }) (component.mixins or [ ])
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
      sublibraries = builtins.filter (build: build != null) (
        map sublibraryBuild (componentDependencyNames component)
      );
      instantiations = map (
        instantiation:
        packageBuilds.${instantiation.package}.components.${instantiation.component}.instantiate
          instantiation
      ) (component.instantiations or [ ]);
    in
    map (build: {
      inherit build;
      flag = "${build.unitId}${renames.${build.unitId} or ""}";
    }) (sublibraries ++ instantiations);

  # Indefinite libraries are only usable through an instantiation.
  hasDefiniteLibrary = components: !(components.lib.indefinite or false);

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
      directBootPackageNames = map (unitId: externalContext.unitsById.${unitId}.name) directBootUnitIds;
      closureIds = externalClosureIdsFor externalContext.unitsById directExternalIds;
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
      localLibraries =
        map (name: {
          build = packageBuilds.${name}.components.lib;
          db = dbAttrFor name;
          expose = [
            "-package"
            name
          ];
        }) localNames
        ++ lib.optional usesOwnLibrary {
          build = componentBuilds.lib;
          db = dbAttrFor pkg.name;
          expose = [
            "-package"
            pkg.name
          ];
        }
        ++ map (unit: {
          inherit (unit) build;
          db = localDbAttr;
          expose = [
            "-package-id"
            unit.flag
          ];
        }) unitBuilds;
      withCode = builtins.filter (library: library.db == "dbFull") localLibraries;
      # GHC prefers later databases. Those with code come last, because the
      # others also list some of the same units, without it.
      orderedLibraries = builtins.filter (library: library.db != "dbFull") localLibraries ++ withCode;
      localFlags = lib.concatMap (
        library:
        [
          "-package-db"
          "${library.build.${library.db}}/lib/package.conf.d"
        ]
        ++ library.expose
        ++ lib.optional (library.db == "dbFull") "-L${library.build.dbFull}/lib"
      ) orderedLibraries;
      localDbs = map (library: library.build.${library.db}) orderedLibraries;
      localDynamicLibraryDirs = map (library: "${library.build.dbFull}/lib") withCode;
    in
    {
      flags = [
        "-hide-all-packages"
        "-no-user-package-db"
      ]
      ++ hackageDbFlags
      ++ localFlags;
      inherit
        closureHackageUnitIds
        directBootPackageNames
        directBootUnitIds
        directHackageUnitIds
        localDbs
        localDynamicLibraryDirs
        ;
    };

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
        && (component.signatures or [ ]) == [ ]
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
      ifaceCanonicalizer
      modulePath
      componentDependencyNames
      componentFlagValues
      componentUnitBuilds
      hasDefiniteLibrary
      stdDevGhcOptions
      parallelMakeFlags
      seedObjectsFor
      componentSourceProjection
      shellArrayLines
      heredocLines
      composePackageDb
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
      sanitizeName
      ;
  };

  buildModuleProgram = import ./module-builder.nix {
    inherit
      lib
      pkgs
      penancePlanner
      ifaceCanonicalizer
      stdDevGhcOptions
      sanitizeName
      shellArrayLines
      ;
  };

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
      ...
    }:
    let
      inherit (dependencyOptions)
        buildInputs
        nativeBuildInputs
        runtimeEnvironment
        runtimeInputs
        ;
      sourceDirs = component.sourceDirs or [ "." ];
      mainPath = modulePath component.main;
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
        ++ ghcOptions
        ++ lib.optionals pkgs.stdenv.hostPlatform.isDarwin [ "-dynamic-too" ];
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
        ++ lib.concatMap (input: [
          "-L${lib.getLib input}/lib"
          "-optl-Wl,-rpath,${lib.getLib input}/lib"
        ]) buildInputs
        ++ stdDevGhcOptions
        ++ componentCabalGhcOptions component
        ++ ghcOptions
        ++ lib.optionals pkgs.stdenv.hostPlatform.isDarwin [ "-dynamic" ];
      cSources = component.cSources or [ ];
      cCompileFlags =
        componentCCompileFlags component ++ map (input: "-optc-I${lib.getDev input}/include") buildInputs;
      objectSuffix = if pkgs.stdenv.hostPlatform.isDarwin then "*.dyn_o" else "*.o";
      directPackageIdShell =
        values:
        lib.concatMapStringsSep "\n" (packageName: ''
          package_id="$(ghc-pkg --global field ${lib.escapeShellArg packageName} id --simple-output)"
          test "$(printf '%s\n' "$package_id" | wc -w | tr -d ' ')" = 1
          package_flags+=("-package-id" "$package_id")
        '') values.directBootPackageNames
        + "\n"
        + lib.concatMapStringsSep "\n" (unitId: ''
          package_id="$(cat ${externalContext.slices.${unitId}}/installed-id)"
          test -n "$package_id"
          package_flags+=("-package-id" "$package_id")
        '') values.directHackageUnitIds;
      packageName = "penance-${sanitizeName pkg.name}-${sanitizeName component.name}";
      runtimeWrapperArgs =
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
      runtimeWrapperArgsShell = lib.concatMapStringsSep " " lib.escapeShellArg runtimeWrapperArgs;
      runField =
        if component.kind == "test-suite" then
          "test"
        else if component.kind == "benchmark" then
          "benchmark"
        else
          "output";
      # A lone Main is as quick to compile as to check.
      seed = seedObjectsFor {
        inherit
          hpkgs
          externalContext
          component
          dependencyOptions
          ;
        previous = if component.modules or [ ] == [ ] then null else previous;
        flagValues = compileFlagValues;
        ghcOptions = componentCabalGhcOptions component ++ ghcOptions;
        # Written below: a module Main no longer needs must not be linked.
        modules = null;
      };
      compileDrv =
        pkgs.runCommand "${packageName}-compile"
          (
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
          )
          ''
                    mkdir -p "$out/build" build foreign-build
                    cp -R ${projectedSource} source
                    chmod -R u+w source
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
            ${directPackageIdShell compileFlagValues}
                    common_flags+=("''${package_flags[@]}")
                    dynamic_library_path=${lib.escapeShellArg (lib.concatStringsSep ":" compileFlagValues.localDynamicLibraryDirs)}
                    export DYLD_LIBRARY_PATH="$dynamic_library_path''${DYLD_LIBRARY_PATH:+:$DYLD_LIBRARY_PATH}"
                    export LD_LIBRARY_PATH="$dynamic_library_path''${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"

                    main_source=""
                    while IFS= read -r source_dir; do
                      candidate="$source_dir/${mainPath}"
                      if [ -f "$candidate" ]; then
                        main_source="$candidate"
                        break
                      fi
                    done <<'SOURCE_DIRS'
            ${heredocLines sourceDirs}
            SOURCE_DIRS
                    test -n "$main_source"

                    ${
                      lib.optionalString (seed.script != "") ''
                        ghc -M -dep-suffix "" -dep-makefile ../modules.mk "''${common_flags[@]}" "$main_source"
                        sed -n 's#^\.\./build/\(.*\)\.o : .*#\1#p' ../modules.mk | sort -u > ../modules
                        ${seed.script}
                      ''
                    }ghc --make -no-link ${parallelMakeFlags} "''${common_flags[@]}" "$main_source"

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
                    done <<'C_SOURCES'
            ${heredocLines cSources}
            C_SOURCES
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
      linkDrv =
        pkgs.runCommand packageName
          (
            {
              nativeBuildInputs = [
                hpkgs.ghc
              ]
              ++ nativeBuildInputs
              ++ lib.optional (runtimeWrapperArgs != [ ]) pkgs.makeWrapper;
              inherit buildInputs;
            }
            // contentAddressedAttrs
          )
          ''
                    mkdir -p "$out/bin"

                    # GHC records these paths in the program, which would then keep the
                    # objects in its closure and depend on how they were built.
                    ln -s ${compileDrv} objects
                    object_args=()
                    while IFS= read -r object; do
                      test -n "$object" || continue
                      object_args+=("objects''${object#${compileDrv}}")
                    done < ${compileDrv}/objects

                    link_flags=(
            ${shellArrayLines linkFlags}
                    )
                    package_flags=()
            ${directPackageIdShell linkFlagValues}
                    link_flags+=("''${package_flags[@]}")

                    ghc "''${link_flags[@]}" "''${object_args[@]}" -o "$out/bin/${binName}"
            ${lib.optionalString (runtimeWrapperArgs != [ ]) ''
              wrapProgram "$out/bin/${binName}" ${runtimeWrapperArgsShell}
            ''}
            ${lib.optionalString runExecutables ''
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
      }
    else if
      component.kind == "executable" || component.kind == "test-suite" || component.kind == "benchmark"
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
    compilerPackages: packageSet: hackageNix: lock:
    let
      hpkgs =
        if compilerPackages != null then
          # Still rejects a lock for an unsupported compiler.
          builtins.seq (compilerAttrFor lock.compiler) compilerPackages
        else
          compilerPackagesFor lock.compiler;
      externalContext = externalContextFor hpkgs packageSet hackageNix lock;
    in
    {
      inherit hpkgs externalContext;
    };

  packageAttrsFromLock =
    srcPath: lockContext: dependencyOptions: lock: ghcOptions: runExecutables:
    { base, keepObjects }:
    let
      inherit (lockContext) hpkgs externalContext;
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
  inherit lowerProject parallelMakeFlags;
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
      lockContext =
        if hasLock then lockContextFor compilerPackages packageSet effectiveHackageNix lock else null;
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
      };
      lockBuild =
        if useLockComponents then
          packageAttrsFromLock srcPath lockContext dependencyOptions lock ghcOptions runExecutables {
            inherit keepObjects;
            base = incrementalBase;
          }
        else
          null;
      # Module mode builds programs; a program build compiles the modules of its
      # package library itself, so libraries have no separate output.
      modulePackages = builtins.listToAttrs (
        map (
          pkg:
          let
            components = builtins.listToAttrs (
              map (component: {
                inherit (component) name;
                value =
                  if component.main or null == null then
                    throw "penanceProject: module mode builds programs; use component mode for `${pkg.name}:${component.name}`"
                  else
                    buildModuleProgram {
                      inherit (lockContext) hpkgs;
                      inherit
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
              // lib.optionalAttrs (packageSet != null) {
                PENANCE_PACKAGE_SET = toString packageSet.__penance.source;
              }
              // runtimeEnvironment
            );
            packages = { };
          }
        else
          { };
      apps = { };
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
