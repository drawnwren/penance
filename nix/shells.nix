# What a development shell of a project contains.
scope:
let
  inherit (scope)
    componentDependencyNames
    externalClosureIdsFor
    lib
    ;
in
{
  # The compiler with the Hackage packages of `rootPackage` and of the project's
  # packages it uses, or of the whole project for `null`.
  shellContentsFor =
    {
      hpkgs,
      externalContext,
      lock,
      ...
    }:
    rootPackage:
    let
      packagesByName = builtins.listToAttrs (
        map (package: lib.nameValuePair package.name package) lock.packages
      );
      itemsFor = map (name: {
        key = name;
        value = packagesByName.${name};
      });
      localPackages =
        if rootPackage == null then
          lock.packages
        else
          map (item: item.value) (
            builtins.genericClosure {
              startSet = itemsFor [ rootPackage.name ];
              operator =
                item:
                itemsFor (
                  builtins.filter (name: packagesByName ? ${name}) (
                    lib.unique (lib.concatMap componentDependencyNames item.value.components)
                  )
                );
            }
          );
      externalUnitIds = externalClosureIdsFor externalContext.unitsById (
        lib.unique (
          lib.concatMap (component: component.externalDepends ++ component.externalExeDepends) (
            lib.concatMap (package: package.components) localPackages
          )
        )
      );
      hackageUnitIds = builtins.filter (
        unitId: externalContext.unitsById.${unitId}.source == "hackage"
      ) externalUnitIds;
      projection = {
        inherit externalUnitIds hackageUnitIds;
        externalPackages = map (unitId: externalContext.unitsById.${unitId}.name) hackageUnitIds;
        localPackages = map (package: package.name) localPackages;
      };
      ghc = hpkgs.ghcWithPackages (_: map (unitId: externalContext.packages.${unitId}) hackageUnitIds);
    in
    {
      inherit ghc;
      environment = {
        PENANCE_LOCK_SCHEMA = lock.schema;
        PENANCE_LOCK_PACKAGES = lib.concatStringsSep " " projection.externalPackages;
        PENANCE_LOCK_UNITS = lib.concatStringsSep " " projection.externalUnitIds;
        PENANCE_LOCAL_PACKAGES = lib.concatStringsSep " " projection.localPackages;
        passthru = {
          penanceGhc = ghc;
          penanceProjection = projection;
        };
      }
      // lib.optionalAttrs (rootPackage != null) {
        PENANCE_PACKAGE = rootPackage.name;
        PENANCE_PACKAGE_PATH = rootPackage.path;
        PENANCE_CABAL_TARGET = rootPackage.name;
      };
    };
}
