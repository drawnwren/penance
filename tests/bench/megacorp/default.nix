# https://github.com/TravisWhitaker/megacorp, built by Penance and by haskell.nix.
#
# megacorp is an overlay for haskell.nix with four packages. Only its GHC changes, to
# 9.12.3, in `ghc-9.12.3.patch`.
{
  penance ? "git+file://${toString ../../..}",
  system ? builtins.currentSystem,
  # The four packages, `cabal.project` and `penance.lock` in one directory.
  sources ? null,
  # Penance builds a shared version of each library too, as haskell.nix does.
  sharedLibraries ? false,
}:
let
  flake = builtins.getFlake penance;
  pkgs = flake.inputs.nixpkgs.legacyPackages.${system};
  inherit (pkgs) lib;

  megacorp = pkgs.applyPatches {
    name = "megacorp-ghc-9.12.3";
    src = builtins.fetchTarball "https://github.com/TravisWhitaker/megacorp/archive/8faca1791960258fcde10a4d8f5c8e012a1a2e37.tar.gz";
    patches = [ ./ghc-9.12.3.patch ];
  };

  packageSources = lib.mapAttrs (_name: package: package.src) (
    import "${megacorp}/corp-packages.nix" pkgs
  );
  pinnedSources = pkgs.applyPatches {
    name = "megacorp-packages";
    src = pkgs.runCommand "megacorp-packages-unpatched" { } ''
      mkdir "$out"
      ${lib.concatStrings (
        lib.mapAttrsToList (name: source: ''
          cp -r ${source} "$out/${name}"
        '') packageSources
      )}
      cp ${./cabal.project} "$out/cabal.project"
      cp ${./penance.lock} "$out/penance.lock"
    '';
    # GHC 9.12 comes with a `text` that exports `show`, and the example was written
    # for an older `vulkan` than megacorp's snapshot has.
    patches = [ ./sdl-triangle.patch ];
  };
  src = if sources == null then pinnedSources else sources;

  # haskell.nix cannot evaluate `vulkan-examples`, also in megacorp as published.
  comparable = [
    "foreign-lib-standalone-hello"
    "haskell-build-acid"
    "vector-fftw"
  ];
  farm =
    name: packages:
    pkgs.linkFarm "megacorp-${name}" (
      lib.concatLists (
        lib.mapAttrsToList (
          package:
          lib.mapAttrsToList (
            component: path: {
              name = "${package}/${lib.replaceStrings [ ":" ] [ "-" ] component}";
              inherit path;
            }
          )
        ) packages
      )
    );

  # The options that megacorp's `overlay.nix` sets.
  ghcOptions = [
    "-fPIC"
    "-fexternal-dynamic-refs"
    "-haddock"
  ];
  compilerPackages = pkgs.haskell.packages.ghc9123.override {
    # Otherwise dependencies are compiled with the stock GHC.
    buildHaskellPackages = compilerPackages;
    ghc = pkgs.haskell.compiler.ghc9123.override { enableRelocatedStaticLibs = true; };
    overrides = _final: previous: {
      mkDerivation =
        arguments:
        previous.mkDerivation (
          arguments
          // {
            configureFlags = (arguments.configureFlags or [ ]) ++ [
              "--ghc-option=-fPIC"
              "--ghc-option=-fexternal-dynamic-refs"
              "--gcc-option=-fPIC"
              "--ghc-option=-haddock"
            ];
          }
        );
    };
  };
  project = flake.lib.${system}.penanceProject {
    inherit src compilerPackages ghcOptions;
    hackageNix = ./nix/penance-hackage;
    keepObjects = sharedLibraries;
    includeRepent = true;
    buildInputs = [ pkgs.fftw ];
    # The Vulkan examples compile their shaders in splices.
    nativeBuildInputs = [
      pkgs.glslang
      pkgs.shaderc
    ];
    # Nixpkgs builds SDL2 on SDL3, which has so many dependencies that their
    # directories do not fit on the linker's command line. Those of `-dev` outputs
    # have nothing to link.
    overrides.sdl2.package =
      { previous, ... }:
      previous.overrideAttrs (old: {
        preConfigure = (old.preConfigure or "") + ''
          configureFlags=$(printf '%s\n' $configureFlags | grep -v -- '^--extra-lib-dirs=.*-dev/lib$' | tr '\n' ' ')
        '';
      });
  };
  penanceComponents = lib.mapAttrs (_name: package: package.components) project.packages;

  # megacorp's own `default.nix`. Its Nixpkgs comes as an archive of the pinned commit
  # instead of a clone with the whole history.
  haskellNixPkgs =
    let
      fetchGit =
        arguments:
        if arguments.url == "https://github.com/nixos/nixpkgs" then
          {
            outPath = builtins.fetchTarball "https://github.com/nixos/nixpkgs/archive/${arguments.rev}.tar.gz";
          }
        else
          builtins.fetchGit arguments;
      base = builtins.scopedImport {
        builtins = builtins // {
          inherit fetchGit;
        };
      } "${megacorp}/default.nix" { };
    in
    # megacorp's own hook for replacing a package.
    base.extend (
      _final: _previous: {
        megacorp.haskellPackageOverrides = [
          (_final: previous: lib.genAttrs comparable (name: previous.${name} // { src = src + "/${name}"; }))
        ];
      }
    );
  # What the .cabal files declare. megacorp's "all" target of
  # foreign-lib-standalone-hello also has a library, which does not exist: its overlay
  # sets `components.library.configureFlags`.
  haskellNixComponents =
    let
      componentsOf = name: haskellNixPkgs.haskell-nix.megacorpPkgSet.config.hsPkgs.${name}.components;
    in
    {
      foreign-lib-standalone-hello."flib:hello" =
        (componentsOf "foreign-lib-standalone-hello").foreignlibs.hello;
      haskell-build-acid."flib:acid" = (componentsOf "haskell-build-acid").foreignlibs.acid;
      vector-fftw = {
        lib = (componentsOf "vector-fftw").library;
        "test:properties" = (componentsOf "vector-fftw").tests.properties;
      };
    };
in
{
  inherit project;
  # A copy of this can be edited and passed back as `sources`.
  sources = pinnedSources;
  all = farm "all" penanceComponents;
  penance = farm "penance" (lib.getAttrs comparable penanceComponents);
  haskell-nix = farm "haskell-nix" haskellNixComponents;
}
