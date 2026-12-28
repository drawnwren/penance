# Consumer flake for scripts/bench-workflows.sh.
#
# The runner copies this file next to a scratch copy of the project and
# overrides the `penance` input with the checkout under test. Penance targets go
# through the public `penanceProject` function; `default` passes no options that
# change how local code is built, so it measures what a new user gets.
{
  description = "Penance workflow benchmark consumer";

  inputs = {
    penance.url = "github:drawnwren/penance";
    nixpkgs.follows = "penance/nixpkgs";
  };

  outputs =
    { nixpkgs, penance, ... }:
    let
      systems = [
        "aarch64-darwin"
        "aarch64-linux"
        "x86_64-darwin"
        "x86_64-linux"
      ];
      localPackages = [
        "workflow-core"
        "workflow-domain"
        "workflow-api"
        "workflow-server"
      ];
      projectFor =
        system: args:
        penance.lib.${system}.penanceProject (
          {
            src = ./project;
            hackageNix = ./project/nix/penance-hackage;
            includeRepent = true;
          }
          // args
        );
      exeOf = project: project.packages.workflow-server.components."exe:workflow-server";
      # Same local work as Penance: -O0, no profiling, no Haddock, no hoogle.
      haskellNixFor =
        system:
        let
          haskellNix = penance.inputs.haskellNix;
          pkgs = import haskellNix.inputs.nixpkgs-unstable {
            inherit system;
            inherit (haskellNix) config;
            overlays = [ haskellNix.overlay ];
          };
        in
        pkgs.haskell-nix.cabalProject' {
          name = "workflow";
          src = pkgs.haskell-nix.cleanSourceHaskell {
            name = "workflow-src";
            src = ./project;
          };
          compiler-nix-name = "ghc9123";
          modules = [
            {
              packages = nixpkgs.lib.genAttrs localPackages (_: {
                ghcOptions = [ "-O0" ];
                doHaddock = false;
                enableLibraryProfiling = false;
                enableProfiling = false;
              });
            }
          ];
        };
    in
    {
      packages = nixpkgs.lib.genAttrs systems (system: {
        penance = exeOf (projectFor system { });
        haskell-nix = (haskellNixFor system).hsPkgs.workflow-server.components.exes.workflow-server;
      });
      devShells = nixpkgs.lib.genAttrs systems (system: {
        penance = (projectFor system { }).devShells.default;
        haskell-nix = (haskellNixFor system).shellFor {
          withHoogle = false;
          tools.cabal = "latest";
        };
      });
    };
}
