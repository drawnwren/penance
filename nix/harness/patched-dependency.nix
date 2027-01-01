# A patch from Nix that adds a dependency to a Hackage package, from the solve to a
# running program.
{
  lib,
  pkgs,
  penanceLib,
}:
let
  src = ../../tests/fixtures/patched-dependency;
  lock = builtins.fromJSON (builtins.readFile (src + "/penance.lock"));
  patchWith =
    patches:
    { previous, ... }:
    previous.overrideAttrs (old: {
      patches = (old.patches or [ ]) ++ patches;
    });
  projectWith =
    arguments:
    penanceLib.penanceProject (
      {
        inherit src;
        hackageNix = src + "/nix/penance-hackage";
        includeRepent = true;
        overrides.records-sop.package = patchWith [ (src + "/records-sop.patch") ];
      }
      // arguments
    );
  unitNamed = name: lib.findFirst (unit: unit.name == name) (throw "no ${name}") lock.externalUnits;
  recordsOf =
    project: project.packages.patched-dependency.externalPackages.${(unitNamed "records-sop").unitId};

  project = projectWith { };
  # Another change to the `.cabal` file, which the lock does not know.
  changedAgain = projectWith {
    overrides.records-sop.package =
      { previous, ... }:
      (patchWith [ (src + "/records-sop.patch") ] { inherit previous; }).overrideAttrs (old: {
        postPatch = (old.postPatch or "") + ''
          sed -i 's/StateVar/StateVar >=1/' records-sop.cabal
        '';
      });
  };
  # The lock from before the patch, which `repent` has to be able to replace.
  staleLock = lock // {
    externalUnits = map (unit: removeAttrs unit [ "patchedCabalSha256" ]) lock.externalUnits;
  };
  stale = projectWith { lockOverride = staleLock; };
  # A change to source files alone fits the lock. Its command has no newline.
  sourceOnly = projectWith {
    overrides = {
      records-sop.package = patchWith [ (src + "/records-sop.patch") ];
      StateVar.package =
        { previous, ... }:
        previous.overrideAttrs (old: {
          postPatch = (old.postPatch or "") + "echo '-- changed' >> src/Data/StateVar.hs";
        });
    };
  };

  # `vector` has a library of benchmarks that no lock includes. Its dependencies
  # must not come from Nixpkgs instead.
  vectorSource = ../../tests/bench/workflows/project;
  vectorProject = penanceLib.penanceProject {
    src = vectorSource;
    hackageNix = vectorSource + "/nix/penance-hackage";
  };
  vectorUnit =
    lib.findFirst (unit: unit.name == "vector") (throw "no vector")
      (builtins.fromJSON (builtins.readFile (vectorSource + "/penance.lock"))).externalUnits;
  vector =
    (builtins.head (builtins.attrValues vectorProject.packages)).externalPackages.${vectorUnit.unitId};
  removed =
    builtins.tryEval
      (recordsOf (projectWith {
        overrides = { };
      })).drvPath;
in
assert !removed.success;
assert
  !(builtins.any (dependency: (dependency.pname or null) == "tasty") vector.propagatedBuildInputs);
pkgs.runCommand "penance-patched-dependency-proof"
  {
    changed = pkgs.testers.testBuildFailure (recordsOf changedAgain);
    unlocked = pkgs.testers.testBuildFailure (recordsOf stale);
  }
  ''
    test "$(${
      project.packages.patched-dependency.components."exe:patched-dependency"
    }/bin/patched-dependency)" = relaxed
    test "$(${
      sourceOnly.packages.patched-dependency.components."exe:patched-dependency"
    }/bin/patched-dependency)" = relaxed
    grep -q 'changed records-sop.cabal since the last solve; run .repent' "$changed/testBuildFailure.log"
    grep -q 'changed records-sop.cabal since the last solve; run .repent' "$unlocked/testBuildFailure.log"

    # Even with a stale lock, `repent` solves with the patch.
    export HOME="$TMPDIR"
    cp -r ${src} project
    chmod -R u+w project
    cd project
    ${stale.apps.repent.program} --no-hie --out new.lock
    cmp new.lock penance.lock
    ${project.apps.repent.program} --no-hie --check penance.lock
    ${sourceOnly.apps.repent.program} --no-hie --check penance.lock

    # The solver sees the patch: without it, the bound on deepseq has no solution.
    if env -u PENANCE_PATCHED ${pkgs.runtimeShell} -c 'grep -v PENANCE_PATCHED ${project.apps.repent.program} > unpatched && ${pkgs.runtimeShell} unpatched --no-hie --out none.lock' > none.log 2>&1; then
      echo "the unpatched package was not refused" >&2
      exit 1
    fi
    grep -q deepseq none.log
    touch "$out"
  ''
