# Lists a haskell.nix package and its components, as `penanceProject` does in `surface`.
{ pkgs }:
name: package:
let
  inherit (package) identifier;
in
pkgs.writeText name (
  builtins.toJSON {
    source = "haskell.nix";
    packages = [ { inherit (identifier) name version; } ];
    components = map (
      {
        component,
        kind,
        derivation,
      }:
      {
        inherit component kind;
        package = identifier.name;
        unitId = derivation.identifier.unit-id;
      }
    ) (import ./haskell-nix-components.nix { inherit (pkgs) lib; } package);
  }
)
