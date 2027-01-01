# The libraries that a component uses, and the flags that show them to GHC.
scope:
let
  inherit (scope)
    externalClosureIdsFor
    isHackageLibrary
    lib
    linksDynamically
    packageDbFlags
    ;
in
rec {
  dependencyPackageName = dependency: builtins.head (lib.splitString " " dependency);

  componentDependencyNames = component: map dependencyPackageName component.dependencies;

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
        }) (builtins.filter (mixin: mixin ? modules) component.mixins)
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
    }) (builtins.filter (instantiation: instantiation ? unitId) component.instantiations);

  # Includes of an indefinite library that still have holes.
  openIncludes =
    component: builtins.filter (instantiation: !(instantiation ? unitId)) component.instantiations;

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
      "$(< ${externalContext.installedIds.${provider.unitId}}):${provider.module}";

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
      packageBuilds,
      localDbAttr,
      # Packages whose code splices run, or null when that is not declared. The
      # others provide only interfaces, which do not change with their code.
      spliceDepends ? null,
    }:
    let
      dbAttrFor =
        name: if spliceDepends == null || builtins.elem name spliceDepends then localDbAttr else "dbIface";
      directExternalIds = component.externalDepends;
      # GHC's own, and then those from Hackage.
      directLibraryUnitIds =
        builtins.filter (unitId: externalContext.unitsById.${unitId}.source == "ghc-boot") directExternalIds
        ++ directHackageUnitIds;
      hackageLibraries = builtins.filter (unitId: isHackageLibrary externalContext.unitsById.${unitId});
      directHackageUnitIds = hackageLibraries directExternalIds;
      closureHackageUnitIds = hackageLibraries (
        externalClosureIdsFor externalContext.unitsById (
          directExternalIds ++ lib.concatMap (build: build.externalDepends) (libraryClosure directLibraries)
        )
      );
      localNames = builtins.filter (
        name:
        !(name == pkg.name && component.name == "lib")
        && packageBuilds ? ${name}
        # An indefinite library is only usable through an instantiation.
        && !(packageBuilds.${name}.components.lib.indefinite or false)
      ) (componentDependencyNames component);
      unitBuilds = componentUnitBuilds { inherit component packageBuilds; };
      mixinsOf = unitId: builtins.filter (mixin: mixin.unitId == unitId) component.mixins;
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
        ++ map (unit: {
          inherit (unit) build;
          db = localDbAttr;
          expose = [
            "-package-id"
            unit.flag
          ];
        }) unitBuilds;
      directLibraries = map (library: library.build) localLibraries;
      closureWith =
        db:
        libraryClosure (
          map (library: library.build) (builtins.filter (library: library.db == db) localLibraries)
        );
      withCode = closureWith "dbFull";
      codeUnitIds = lib.genAttrs (map (build: build.unitId) withCode) (_: true);
      withoutCode = builtins.filter (build: !(codeUnitIds ? ${build.unitId})) (closureWith "dbIface");
      localFlags =
        packageDbFlags localDbs
        ++ lib.concatMap (library: library.expose) localLibraries
        ++ map (directory: "-L${directory}") localDynamicLibraryDirs;
      includes = openIncludes component;
      indefiniteFlags = packageDbFlags (
        lib.unique (
          lib.concatMap (
            include: packageBuilds.${include.package}.components.${include.component}.indefiniteDbs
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
            package_id="$(< ${externalContext.installedIds.${unitId}})"
          ''
          + lib.concatMapStrings expose (if includes == [ ] then [ { hiding = [ ]; } ] else includes)
        ) directLibraryUnitIds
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
      ++ packageDbFlags (map (unitId: externalContext.slices.${unitId}) closureHackageUnitIds)
      ++ localFlags
      ++ indefiniteFlags;
      inherit
        directLibraries
        closureHackageUnitIds
        directHackageUnitIds
        directLibraryUnitIds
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
      components = lib.concatMap (pkg: pkg.components) lock.packages;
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
        else if !component.needsFullDb then
          [ ]
        else if component.spliceDepends == null then
          localPackages names
        else
          # Splices can always run sublibraries.
          localPackages (component.spliceDepends ++ builtins.filter (lib.hasInfix ":") names);
      item = key: { inherit key; };
      usesBackpack = builtins.any (
        component: component.instantiations != [ ] || component.holes != [ ]
      ) components;
    in
    # What fills a signature is not among the dependencies.
    if usesBackpack then
      packages
    else
      builtins.listToAttrs (
        map ({ key }: lib.nameValuePair key true) (
          builtins.genericClosure {
            startSet = map item (lib.concatMap (pkg: lib.concatMap (usedBy pkg) pkg.components) lock.packages);
            operator =
              { key }:
              map item (
                lib.concatMap (component: localPackages (componentDependencyNames component)) (
                  builtins.filter (component: component.kind == "library") packages.${key}.components
                )
              );
          }
        )
      );
}
