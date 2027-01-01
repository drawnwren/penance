# Shared package sets: one solved version of every Hackage package for many projects.
scope:
let
  inherit (scope)
    lib
    ;
in
rec {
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
}
