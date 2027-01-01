# `penanceProject`, from a lock to packages, checks and shells.
scope:
let
  inherit (scope)
    buildLocalLibrary
    buildLocalProgram
    buildModuleProgram
    compilerAttrFor
    compilerPackagesFor
    compilerToolsFor
    componentBinName
    dynamicPackages
    externalContextFor
    lib
    lowerProject
    patchedPackagesFor
    pkgs
    repent
    sanitizeName
    shellContentsFor
    validatePackageSetLock
    ;
in
rec {
  # The planner leaves out empty fields of a component.
  componentDefaults =
    lib.genAttrs [
      "ccOptions"
      "asmOptions"
      "cmmOptions"
      "cppOptions"
      "cxxOptions"
      "defaultExtensions"
      "dependencies"
      "externalDepends"
      "externalExeDepends"
      "extraFiles"
      "extraFrameworkDirs"
      "extraGhciLibs"
      "extraLibDirs"
      "extraLibs"
      "foreignSources"
      "frameworks"
      "generated"
      "ghcOptions"
      "holes"
      "hsc2hsOptions"
      "includeDirs"
      "includes"
      "installIncludes"
      "instantiations"
      "ldOptions"
      "mixins"
      "modules"
      "pkgconfigDepends"
      "signatures"
      "unsupported"
    ] (_field: [ ])
    // {
      spliceDepends = null;
    };

  # Maps over the components of every package of the lock.
  forComponents =
    lock: build:
    builtins.listToAttrs (
      map (
        pkg:
        lib.nameValuePair pkg.name (
          builtins.listToAttrs (
            map (component: lib.nameValuePair component.name (build pkg component)) pkg.components
          )
        )
      ) lock.packages
    );

  surfaceFromLock =
    lock:
    let
      packages = map (pkg: {
        package = pkg.name;
        inherit (pkg) version;
        components = map (component: {
          inherit (component) kind;
          component = component.name;
        }) pkg.components;
      }) lock.packages;
      modules = lib.concatMap (
        pkg:
        lib.concatMap (
          component:
          let
            listedModules = lib.remove component.main component.modules;
            moduleNames = listedModules ++ lib.optional (component.main != null) "Main";
          in
          map (module: {
            package = pkg.name;
            component = component.name;
            inherit module;
          }) moduleNames
        ) pkg.components
      ) lock.packages;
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

  # Every component of a project, each built by one derivation.
  packageBuildsFor =
    {
      lock,
      externalContext,
      ...
    }@project:
    {
      base,
      keepObjects,
      packageNames,
      splitPrograms,
    }:
    let
      # Module mode always compiles with `-dynamic-too` for splices.
      dynamicLibraries =
        if
          splitPrograms
          && builtins.any (pkg: builtins.any (component: component.needsFullDb) pkg.components) lock.packages
        then
          lib.genAttrs (map (pkg: pkg.name) lock.packages) (_name: true)
        else
          dynamicPackages lock;
      componentBuilds = forComponents lock (
        pkg: component:
        (if component.kind == "library" then buildLocalLibrary else buildLocalProgram) (
          project
          // {
            inherit
              pkg
              component
              packageBuilds
              keepObjects
              ;
            dynamic = dynamicLibraries ? ${pkg.name};
            previous =
              if base == null then null else base.packages.${pkg.name}.components.${component.name} or null;
          }
        )
      );
      packagesByName = lib.listToAttrs (map (pkg: lib.nameValuePair pkg.name pkg) lock.packages);
      # Nix looks through the names here for any output of a flake, also for the
      # shell or app that a stale lock has to be solved with again.
      packageBuilds = lib.genAttrs packageNames (
        name:
        let
          pkg = packagesByName.${name};
          components = componentBuilds.${name};
          packageDefault =
            components.lib or components."exe:${pkg.name}"
              or (pkgs.writeText "penance-${sanitizeName pkg.name}-components.json" (
                builtins.toJSON {
                  inherit (pkg) name version;
                  components = builtins.attrNames components;
                }
              ));
        in
        packageDefault
        // {
          inherit components;
          externalPackages = externalContext.packages;
          externalUnits = externalContext.slices;
        }
      );
    in
    packageBuilds;

  # Module mode splits up programs, with their package's library. Other
  # libraries are built, and shared, as in component mode.
  modulePackagesFor =
    { lock, ... }@project:
    packageBuilds:
    let
      components = forComponents lock (
        pkg: component:
        if component.main == null then
          packageBuilds.${pkg.name}.components.${component.name}
        else
          buildModuleProgram (project // { inherit packageBuilds pkg component; })
      );
    in
    builtins.mapAttrs (name: _: { components = components.${name}; }) packageBuilds;

  # Runs every test suite and benchmark.
  checksFor =
    lock: packageBuilds:
    lib.concatMapAttrs
      (
        package:
        lib.concatMapAttrs (
          component: program:
          let
            name = "${sanitizeName package}-${sanitizeName component}";
          in
          lib.optionalAttrs (program != null) {
            ${name} = pkgs.runCommand "penance-check-${name}" { } ''
              mkdir -p "$out"
              ${program} > "$out/output.txt"
            '';
          }
        )
      )
      (
        forComponents lock (
          pkg: component:
          if component.kind == "test-suite" || component.kind == "benchmark" then
            "${packageBuilds.${pkg.name}.components.${component.name}}/bin/${componentBinName component}"
          else
            null
        )
      );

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
      # With this, `pkg-config` finds the libraries.
      nativeBuildInputs =
        args.nativeBuildInputs or [ ] ++ lib.optional (buildInputs != [ ]) pkgs.pkg-config;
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
      srcPath = if projectRoot == "." then src else src + "/${projectRoot}";
      lockPath = if builtins.isPath lockFile then lockFile else srcPath + "/${lockFile}";
      hasLock = lockOverride != null || builtins.pathExists lockPath;
      withRepent = includeRepent && repent != null;

      # The lock as it is in the file, which may not fit this project any more. What
      # `repent` needs comes from here, and the names of the outputs, so that it can
      # solve a stale lock again.
      rawLock =
        if lockOverride != null then lockOverride else builtins.fromJSON (builtins.readFile lockPath);
      solverField =
        argument: value: field:
        if value != null then
          value
        else if hasLock then
          rawLock.${field}
        else
          throw "penanceProject: `${argument}` is required when no penance.lock exists";
      projectCompiler = solverField "compiler" compiler "compiler";
      projectIndexState = solverField "index-state" index-state "indexState";
      solverPackages = compilerPackagesFor projectCompiler;
      # The next solve follows the project arguments, not the current lock;
      # otherwise `repent` could never move to a new compiler or index state.
      solverEnvironment = {
        PENANCE_COMPILER = projectCompiler;
        PENANCE_GHC_PKG = "${solverPackages.ghc}/bin/ghc-pkg";
        PENANCE_INDEX_STATE = projectIndexState;
      }
      // lib.optionalAttrs (packageSet != null) {
        PENANCE_PACKAGE_SET = toString packageSet.__penance.source;
      }
      // lib.optionalAttrs (packageSet == null && overrides != { }) {
        PENANCE_PATCHED = "${patchedPackagesFor solverPackages hackageNix (
          if hasLock then rawLock else null
        ) overrides}";
      };
      solve = pkgs.writeShellApplication {
        name = "repent";
        runtimeInputs = [ repent ] ++ nativeBuildInputs;
        runtimeEnv =
          solverEnvironment
          # Cabal compares the versions with those in `pkgconfig-depends`.
          // lib.optionalAttrs (buildInputs != [ ]) {
            PKG_CONFIG_PATH =
              lib.concatMapStringsSep ":"
                (directory: lib.makeSearchPathOutput "dev" directory (lib.closePropagation buildInputs))
                [
                  "lib/pkgconfig"
                  "share/pkgconfig"
                ];
          };
        text = ''
          exec repent "$@"
        '';
      };

      # What the `.cabal` files of now and the lock make together.
      lowering =
        if lockOverride.schema or null == "penance/lowered-lock/2" then
          {
            project = lockOverride;
            error = null;
          }
        else
          lowerProject {
            src = srcPath;
            lockText =
              if lockOverride != null then builtins.toJSON lockOverride else builtins.readFile lockPath;
          };
      # The result of the last solve. It does not depend on the `.cabal` files, so
      # shells work from this while the lock is stale.
      solved =
        let
          checked =
            if
              !(builtins.elem (rawLock.schema or null) [
                "penance/lock/3"
                "penance/lowered-lock/2"
              ])
            then
              # Of another version of Penance, which the planner refuses.
              lowering.project
            else if packageSet != null then
              validatePackageSetLock packageSet rawLock
            else if rawLock ? packageSetHash then
              throw "penanceProject: lock references a package set but no `packageSet` was provided"
            else
              rawLock;
        in
        checked // { externalUnits = map (unit: { component = null; } // unit) checked.externalUnits; };
      # Every build needs this.
      lock = lowering.project // {
        inherit (solved) externalUnits;
        packages = map (
          pkg: pkg // { components = map (component: componentDefaults // component) pkg.components; }
        ) lowering.project.packages;
      };
      # The package set's overrides, and then the project's.
      packageDefinitions =
        let
          locked = map (unit: unit.name) (
            builtins.filter (unit: unit.source == "hackage") solved.externalUnits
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
      hpkgs =
        if compilerPackages != null then
          # Still rejects a lock for an unsupported compiler.
          builtins.seq (compilerAttrFor solved.compiler) compilerPackages
        else
          compilerPackagesFor solved.compiler;
      # What every component's builder takes.
      project = {
        inherit
          hpkgs
          srcPath
          lock
          ghcOptions
          runExecutables
          ;
        externalContext = externalContextFor hpkgs packageDefinitions (
          if packageSet == null then
            hackageNix
          else if hackageNix != null && hackageNix != packageSet.__penance.hackageNix then
            throw "penanceProject: hackageNix conflicts with the selected package set"
          else
            packageSet.__penance.hackageNix
        ) solved;
        dependencyOptions = {
          inherit
            buildInputs
            nativeBuildInputs
            runtimeEnvironment
            runtimeInputs
            ;
        };
      };
      packageBuilds = packageBuildsFor project {
        inherit keepObjects;
        base = incrementalBase;
        packageNames = map (package: package.name) rawLock.packages;
        splitPrograms = mode == "module";
      };
      shellFor =
        { ghc, environment }:
        pkgs.mkShell (
          {
            packages = [
              ghc
              pkgs.cabal-install
            ]
            ++ lib.optional withRepent repent
            ++ nativeBuildInputs
            ++ runtimeInputs;
            inherit buildInputs;
          }
          // solverEnvironment
          // environment
          // runtimeEnvironment
        );
      # For the first solve, which has no dependencies yet, or a new start.
      solverShell = {
        inherit (solverPackages) ghc;
        environment = { };
      };
      lockShellFor =
        rootPackage:
        let
          contents = shellContentsFor (project // { lock = solved; }) rootPackage;
          usable = !withRepent || (builtins.tryEval contents.ghc.drvPath).success;
          reason =
            if lowering.error == null then
              "the dependencies in the lock do not evaluate, as building a package shows; run `repent`"
            else
              lowering.error;
        in
        lib.warnIf (lowering.error != null || !usable) "penanceProject: ${reason}. This shell has ${
          if usable then "the dependencies of the last solve" else "only GHC and `repent`"
        }." (shellFor (if usable then contents else solverShell));
      fromLock = mode == "component" && hasLock;
    in
    {
      compiler = projectCompiler;
      indexState = projectIndexState;
      packageSetHash = if packageSet == null then null else packageSet.__penance.hash;
      inherit projectRoot incrementalBase;
      tools = compilerToolsFor projectCompiler;
      packages =
        if !hasLock then
          throw "penanceProject: no lock at ${toString lockPath}; run `repent` to create it"
        else if mode == "component" then
          packageBuilds
        else if mode == "module" then
          modulePackagesFor project packageBuilds
        else
          throw "penanceProject: unsupported mode `${mode}`; use `component` or `module`";
      checks = lib.optionalAttrs fromLock (checksFor lock packageBuilds);
      devShells =
        if fromLock then
          {
            default = lockShellFor null;
            packages = builtins.listToAttrs (
              map (package: lib.nameValuePair package.name (lockShellFor package)) rawLock.packages
            );
          }
        else if mode == "component" && withRepent then
          {
            default = shellFor solverShell;
            packages = { };
          }
        else
          { };
      apps = lib.optionalAttrs withRepent {
        repent = {
          type = "app";
          program = "${solve}/bin/repent";
          meta.description = "Solve the project's dependencies again";
        };
      };
      surface =
        if fromLock then
          surfaceFromLock lock
        else
          throw "penanceProject: `surface` needs a lock and component mode";
      capabilities = {
        lockEvaluation = fromLock;
        dynamicDerivations = mode == "module" && hasLock;
      };
    };
}
