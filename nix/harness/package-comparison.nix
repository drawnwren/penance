# The outputs of the flake that `scripts/package-project.sh` writes. It builds one
# package from Hackage with Penance and with haskell.nix.
{ penance, directory }:
let
  arguments = builtins.fromJSON (builtins.readFile (directory + "/arguments.json"));
  inherit (arguments) name resolver system;
  pkgs = import penance.inputs.nixpkgs { inherit system; };
  inherit (pkgs) lib;
  inherit (penance.inputs) haskellNix;
  haskellNixPkgs = import haskellNix.inputs.nixpkgs-unstable {
    inherit system;
    overlays = [ haskellNix.overlay ];
    inherit (haskellNix) config;
  };
  src = directory + "/project";
  penanceSurface =
    (penance.lib.${system}.penanceProject {
      inherit src;
      inherit (arguments) compiler;
      index-state = arguments.indexState;
      mode = "component";
    }).surface;

  projectArguments = {
    src = haskellNixPkgs.haskell-nix.cleanSourceHaskell {
      name = "${name}-src";
      inherit src;
    };
    compiler-nix-name = arguments.compilerNixName;
  };
  haskellNixProject =
    if resolver == null then
      haskellNixPkgs.haskell-nix.cabalProject' (
        projectArguments
        // {
          inherit name;
          index-state = arguments.indexState;
          cabalProject = builtins.readFile (src + "/cabal.project");
          cabalProjectLocal = "";
          cabalProjectFreeze = "";
          configureArgs = "";
        }
      )
    else
      haskellNixPkgs.haskell-nix.stackProject' (projectArguments // { stackYaml = "stack.yaml"; });
  package = haskellNixProject.hsPkgs.${name};
  haskellNixSurface = import ./haskell-nix-surface.nix {
    inherit pkgs;
  } "haskell-nix-${name}-surface.json" package;

  # Everything haskell.nix builds for the package, and what that needs.
  targets = map (component: component.derivation) (
    import ./haskell-nix-components.nix { inherit lib; } package
  );
  # A package of the compiler has no `component-id`.
  node =
    component:
    let
      inherit (component) identifier;
      ids = [
        (identifier.component-id or null)
        (identifier.unit-id or null)
        "${identifier.name}:${identifier.version}"
      ];
    in
    {
      key = lib.findFirst (id: id != null) null ids;
      inherit component;
    };
  describe =
    { key, component }:
    {
      inherit key;
      drvPath = component.drvPath or null;
      package = component.identifier.name;
      inherit (component.identifier) version;
    };
  closure = map describe (
    builtins.genericClosure {
      startSet = map node targets;
      operator = { component, ... }: map node (component.config.depends or [ ]);
    }
  );
  closureJson = builtins.toJSON {
    source = "haskell.nix";
    inherit (arguments) compiler compilerNixName;
    inherit resolver;
    package = { inherit (arguments) name version; };
    counts = {
      targetComponents = builtins.length targets;
      dependencyClosure = builtins.length closure;
    };
    targetComponents = map (target: describe (node target)) targets;
    dependencyClosure = closure;
  };
in
{
  packages.${system} = {
    inherit haskellNixSurface penanceSurface;
    surfaceParity =
      pkgs.runCommand "${name}-surface-parity"
        {
          nativeBuildInputs = [
            pkgs.diffutils
            pkgs.jq
            pkgs.perl
          ];
        }
        ''
          mkdir -p "$out"
          bash ${../../scripts/validate-surface-parity.sh} \
            ${penanceSurface} \
            ${haskellNixSurface} \
            ${src + "/${name}-${arguments.version}/${name}.cabal"} \
            "$out"
        '';
    buildClosure =
      pkgs.runCommand "${name}-build-closure"
        {
          # With its context, this text would need all outputs of everything that the
          # derivations it names were built from, down to the bootstrap tools.
          closure = builtins.unsafeDiscardStringContext closureJson;
          passAsFile = [ "closure" ];
          inherit targets;
        }
        ''
          mkdir -p "$out"
          cp "$closurePath" "$out/dependency-closure.json"
          printf '%s\n' $targets > "$out/target-component-store-paths.txt"
        '';
  };
}
