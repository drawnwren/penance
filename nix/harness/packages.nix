# The flake's packages: programs, proofs, and both sides of each benchmark.
{
  ghcWasm,
  haskellNix,
  forAllSystems,
  pkgsFor,
  stackageResolver,
  hackageStateVarVersion,
  ...
}:
forAllSystems (
  system:
  let
    # Each group gets what the groups before it define. Its `packages` are outputs
    # of the flake, and its `scope` is only for later groups.
    groups =
      builtins.foldl'
        (
          before: group:
          let
            new = import group before.scope;
          in
          {
            scope = before.scope // new.scope // new.packages;
            packages = before.packages // new.packages;
          }
        )
        {
          scope = {
            inherit
              ghcWasm
              haskellNix
              hackageStateVarVersion
              pkgsFor
              stackageResolver
              system
              ;
          };
          packages = { };
        }
        [
          ./packages/foundation
          ./packages/tooling
          ./packages/penance
          ./packages/haskell-nix
          ./packages/comparisons
          ./packages/repent
          ./packages/dynamic-derivations
        ];
  in
  groups.packages
  // {
    default = groups.scope.repentTool;
    docs = groups.scope.penanceDocs;
    repent = groups.scope.repentTool;
  }
)
