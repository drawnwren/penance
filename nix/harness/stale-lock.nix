# A lock that does not fit the project any more must not keep anyone from the
# `repent` that replaces it. Only builds need a lock that fits.
{
  lib,
  pkgs,
  penanceLib,
}:
let
  src = ../../tests/fixtures/patched-dependency;
  inherit (import ./lock.nix { inherit lib; }) editComponent readLock;
  lock = readLock src;
  projectWith =
    arguments:
    penanceLib.penanceProject (
      {
        inherit src;
        hackageNix = src + "/nix/penance-hackage";
        includeRepent = true;
        overrides.records-sop.package =
          { previous, ... }:
          previous.overrideAttrs (old: {
            patches = (old.patches or [ ]) ++ [ (src + "/records-sop.patch") ];
          });
      }
      // arguments
    );
  current = projectWith { };

  # The `.cabal` file has other dependencies than these.
  edited = editComponent "exe:patched-dependency" (_: { dependencies = [ "base" ]; }) lock;
  older = lock // {
    schema = "penance/lock/2";
  };
  # Shells keep the packages of the last solve if that still evaluates.
  keeping = {
    edited.lockOverride = edited;
    bounds.lockOverride = lock // {
      allowNewer = [ ];
    };
  };
  starting = {
    older.lockOverride = older;
    override.overrides.StateVar.version = "9";
    expression.hackageNix = ./.;
  };
  stale = builtins.mapAttrs (_: projectWith) (keeping // starting);

  evaluates = value: (builtins.tryEval value).success;
  # What `nix develop .#NAME` and `nix run .#repent` read, besides the output itself.
  reaches =
    project:
    builtins.attrNames project.packages == builtins.attrNames current.packages
    && builtins.attrNames project.devShells.packages == builtins.attrNames current.devShells.packages
    && evaluates project.apps.repent.program
    && lib.all (shell: evaluates shell.drvPath) (
      [ project.devShells.default ] ++ builtins.attrValues project.devShells.packages
    );
  refusesBuild =
    project: lib.all (package: !(evaluates package.drvPath)) (builtins.attrValues project.packages);

  # Solves again in the shell of a stale project.
  solveIn =
    name:
    let
      shell = stale.${name}.devShells.default;
    in
    pkgs.runCommand "penance-stale-lock-${name}"
      {
        inherit (shell)
          nativeBuildInputs
          PENANCE_COMPILER
          PENANCE_GHC_PKG
          PENANCE_INDEX_STATE
          PENANCE_PATCHED
          ;
        staleLock = builtins.toJSON keeping.${name}.lockOverride or starting.${name}.lockOverride;
        passAsFile = [ "staleLock" ];
      }
      ''
        export HOME="$TMPDIR"
        cp -R ${src} project
        chmod -R u+w project
        cd project
        cp "$staleLockPath" penance.lock
        repent
        cmp penance.lock ${src}/penance.lock
        touch "$out"
      '';
in
assert lib.all reaches (builtins.attrValues stale);
assert lib.all refusesBuild (builtins.attrValues stale);
assert lib.all (
  name:
  stale.${name}.devShells.default.penanceGhc.drvPath == current.devShells.default.penanceGhc.drvPath
) (builtins.attrNames keeping);
assert lib.all (name: !(stale.${name}.devShells.default ? penanceGhc)) (
  builtins.attrNames starting
);
# Without `repent` in it, a shell that cannot have the packages is of no use.
assert evaluates
  (projectWith (keeping.edited // { includeRepent = false; })).devShells.default.drvPath;
assert
  !(evaluates (projectWith (starting.older // { includeRepent = false; })).devShells.default.drvPath);
# Module mode has no shells, but `repent` runs from there too.
assert
  let
    project = projectWith (keeping.edited // { mode = "module"; });
  in
  builtins.attrNames project.packages == builtins.attrNames current.packages
  && evaluates project.apps.repent.program;
pkgs.linkFarm "penance-stale-lock" (
  lib.genAttrs [
    "edited"
    "older"
  ] solveIn
)
