# Hackage packages: how Nixpkgs builds them, with the project's overrides, and the
# slice of each that one unit of the lock stands for.
scope:
let
  inherit (scope)
    bootUnitIdsFor
    compilerPackagesFor
    contentAddressedAttrs
    lib
    pkgs
    sanitizeName
    ;
in
rec {
  externalUnitsById =
    lock:
    builtins.listToAttrs (
      map (unit: {
        name = unit.unitId;
        value = unit;
      }) lock.externalUnits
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
          }) (item.value.depends ++ item.value.exeDepends);
      }
    );

  # The library that a unit stands for: "lib", "lib:NAME", or null for programs.
  externalLibrary =
    unit:
    # Cabal's `plan.json` has null for a package that it builds as a whole.
    if unit.component == null || unit.component == "lib" then
      "lib"
    else if lib.hasPrefix "lib:" unit.component then
      unit.component
    else
      null;

  # Whether the project builds the library of this unit, unlike GHC's own.
  isHackageLibrary = unit: unit.source == "hackage" && externalLibrary unit != null;

  buildExternalSlice =
    hpkgs: unit: package:
    let
      sliceName = "${sanitizeName unit.name}-${sanitizeName unit.version}-${unit.flagHash}";
      library = externalLibrary unit;
      # The line that names the library in its package database entry.
      registration =
        if library == "lib" then
          {
            field = "name";
            value = unit.name;
          }
        else
          {
            field = "lib-name";
            value = lib.removePrefix "lib:" library;
          };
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
                sed -n 's/^${registration.field}:[[:space:]]*//p' "$candidate" \
                  | head -n 1
              )"
              if test "$candidate_identity" = ${lib.escapeShellArg registration.value}; then
                printf '%s\n' "$candidate"
              fi
            done \
          | sort \
          > "$TMPDIR/confs"
        test "$(wc -l < "$TMPDIR/confs" | tr -d ' ')" = 1
        conf="$(cat "$TMPDIR/confs")"
        ghc-pkg --force --package-db "$out/lib/package.conf.d" register "$conf"
        ghc-pkg --package-db "$out/lib/package.conf.d" field '*' id --simple-output > "$out/installed-id"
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
          expression =
            if unit == null || hackageNix == null then null else hackageNix + "/${unit.nixExpression}";
          base =
            if expression != null && builtins.pathExists expression then
              callHackageExpression hpkgs { } expression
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
      # The units of a package: its components, if Cabal builds them one by one.
      unitsByPackage = lib.groupBy (unit: "${unit.name}-${unit.version}") (
        builtins.filter (unit: unit.source == "hackage") lock.externalUnits
      );
      siblingsOf = unit: unitsByPackage."${unit.name}-${unit.version}";
      closureIdsById = builtins.mapAttrs (
        unitId: _unit: externalClosureIdsFor unitsById [ unitId ]
      ) unitsById;
      # Nixpkgs builds all libraries from a package together, so a main library and
      # the internal sublibraries it uses must come from one derivation. A second one,
      # for the sublibrary alone, would not know the main library's locked
      # dependencies, and bring in other builds of them. Prefer the main library whose
      # unit closure owns this component; packages without a main library fall back to
      # the component's own derivation.
      ownerOf = builtins.mapAttrs (
        unitId: unit:
        if isHackageLibrary unit then
          (lib.findFirst (
            candidate:
            externalLibrary candidate == "lib"
            && candidate.flagHash == unit.flagHash
            && builtins.elem unitId closureIdsById.${candidate.unitId}
          ) unit (siblingsOf unit)).unitId
        else
          unitId
      ) unitsById;
      packages = lib.fix (
        self:
        builtins.mapAttrs (
          unitId: unit:
          if unit.source == "ghc-boot" then
            hpkgs.${unit.name}
              or (throw "penanceProject: compiler package set has no GHC boot package `${unit.name}`")
          else if ownerOf.${unitId} != unitId then
            self.${ownerOf.${unitId}}
          else
            let
              packageDefinition = packageDefinitions.${unit.name} or { };

              # cabal2nix functions consume package-named arguments, while the
              # lock may contain several component-qualified units with that
              # name. listToAttrs provides the deterministic package argument;
              # unit identity remains intact in the lock graph and slices.
              namedDependencies = builtins.listToAttrs (
                map (id: lib.nameValuePair unitsById.${id}.name self.${id}) (
                  solvedDependencyIds "depends" ++ solvedDependencyIds "exeDepends"
                )
              );
              # Nixpkgs builds a package's components together, so what its
              # sublibraries depend on counts too.
              solvedDependencyIds =
                let
                  siblingIds = map (sibling: sibling.unitId) (siblingsOf unit);
                  needed = lib.intersectLists siblingIds closureIdsById.${unitId};
                in
                field:
                lib.subtractLists siblingIds (lib.unique (lib.concatMap (id: unitsById.${id}.${field}) needed));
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
              # The solver leaves out sublibraries and programs that nothing uses,
              # such as the benchmarks of `vector`. Building them would bring in packages that
              # are not locked, and with those a second build of some that are.
              onlyMainLibrary =
                builtins.all (other: other.component == "lib") (siblingsOf unit)
                && !(packageDefinition ? src)
                && builtins.any (name: !(namedDependencies ? ${name})) (expressionDepends expression);
              # The lock knows the dependencies of a changed `.cabal` file, the
              # expression does not.
              solvedDependencies = builtins.mapAttrs (_: map (id: self.${id})) {
                libraries = solvedDependencyIds "depends";
                tools = solvedDependencyIds "exeDepends";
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
        if isHackageLibrary unit then buildExternalSlice hpkgs unit packages.${unitId} else null
      ) unitsById;
      bootUnitIds = bootUnitIdsFor hpkgs.ghc;
      # Files with the id that each library is installed under, which only the
      # build knows.
      installedIds = builtins.mapAttrs (
        unitId: unit:
        if unit.source == "ghc-boot" then
          "${bootUnitIds}/${unit.name}"
        else
          "${slices.${unitId}}/installed-id"
      ) unitsById;
    in
    {
      inherit
        unitsById
        closureIdsById
        packages
        slices
        installedIds
        ;
    };
}
