# Scoped `allow-newer`, from the solve to a running program.
{
  lib,
  pkgs,
  penanceLib,
  repent,
}:
let
  src = ../../tests/fixtures/allow-newer;
  inherit (import ./lock.nix { inherit lib; }) readLock unitNamed;
  lock = readLock src;
  projectWith =
    lockOverride:
    penanceLib.penanceProject {
      inherit src lockOverride;
      hackageNix = src + "/nix/penance-hackage";
    };
  externalOf =
    project: name: project.packages.allow-newer.externalPackages.${(unitNamed name lock).unitId};
  editRelaxed =
    edit:
    projectWith (
      lock
      // {
        externalUnits = map (unit: if unit ? relaxedBounds then edit unit else unit) lock.externalUnits;
      }
    );

  project = projectWith null;
  records = externalOf project "records-sop";

  # The same unit with its exceptions removed, or recorded against other bounds.
  unrelaxed = editRelaxed (unit: removeAttrs unit [ "relaxedBounds" ]);
  tampered = editRelaxed (
    unit:
    unit
    // {
      relaxedBounds = map (
        bound:
        bound
        // {
          ranges = map (range: range // { original = ">=1 && <2"; }) bound.ranges;
        }
      ) unit.relaxedBounds;
    }
  );
  # A shared package set with a relaxed bound, and the hash that `repent
  # --package-set-out` wrote to the lock for it.
  sharing = penanceLib.penanceProject {
    inherit src;
    lockOverride = lock // {
      packageSetHash = "sha256:56eafe476faaca7e71ea198546da55ff8afc2d5d581e573616df57fe4d055a64";
    };
    packageSet = penanceLib.packageSet {
      source = src + "/package-set.nix";
      hackageNix = src + "/nix/penance-hackage";
    };
  };
  # Nix's own `patches`, on top of the relaxed bounds.
  patchedProject = penanceLib.penanceProject {
    inherit src;
    hackageNix = src + "/nix/penance-hackage";
    overrides.records-sop.package =
      { previous, ... }:
      previous.overrideAttrs (old: {
        patches = (old.patches or [ ]) ++ [
          (pkgs.writeText "new-file.patch" ''
            --- /dev/null
            +++ b/patched
            @@ -0,0 +1 @@
            +patched
          '')
        ];
        postInstall = (old.postInstall or "") + "cp patched $out/patched";
      });
  };
  misnamed =
    builtins.tryEval
      (externalOf (penanceLib.penanceProject {
        inherit src;
        hackageNix = src + "/nix/penance-hackage";
        overrides.record-sop = { };
      }) "records-sop").drvPath;
  failureOf = import ./build-failure.nix pkgs;

  undeclared = builtins.tryEval (projectWith (removeAttrs lock [ "allowNewer" ])).compiler;
  undeclaredPackages = builtins.tryEval (
    builtins.deepSeq (builtins.attrNames
      (projectWith (removeAttrs lock [ "allowNewer" ])).packages
    ) true
  );

  # Two local packages need the same dependency; only the entry's own package
  # may exceed its bound.
  consumer = name: ''
    cabal-version: 3.0
    name: ${name}
    version: 0
    build-type: Simple
    library
      default-language: Haskell2010
      build-depends: base, deepseq ${if name == "strict-low" then ">=99" else ">=1.3 && <1.5"}
  '';
in
assert undeclared.success -> !undeclaredPackages.success;
assert !misnamed.success;
# Only the relaxed unit changes identity.
assert (externalOf unrelaxed "records-sop").drvPath != records.drvPath;
assert (externalOf unrelaxed "generics-sop").drvPath == (externalOf project "generics-sop").drvPath;
pkgs.runCommand "penance-allow-newer-proof"
  {
    nativeBuildInputs = [ repent ];
    bounded = failureOf (externalOf unrelaxed "records-sop");
    mismatched = failureOf (externalOf tampered "records-sop");
    first = consumer "first";
    second = consumer "second";
    strictLow = consumer "strict-low";
    passAsFile = [
      "first"
      "second"
      "strictLow"
    ];
  }
  ''
    test "$(${project.packages.allow-newer.components."exe:allow-newer"}/bin/allow-newer)" = relaxed
    test "$(${sharing.packages.allow-newer.components."exe:allow-newer"}/bin/allow-newer)" = relaxed
    test "$(${
      patchedProject.packages.allow-newer.components."exe:allow-newer"
    }/bin/allow-newer)" = relaxed
    grep -qx patched ${externalOf patchedProject "records-sop"}/patched

    # Without the exceptions Cabal still refuses the build.
    grep -q 'deepseq >=1.3 && <1.5' "$bounded/testBuildFailure.log"
    grep -q 'cannot relax bounds of records-sop-0.1.1.1.*deepseq' "$mismatched/testBuildFailure.log"

    export HOME="$TMPDIR"
    solve() {
      (cd "$1" && repent --index-state ${lock.indexState} --out penance.lock 2>&1)
    }
    project() {
      mkdir -p "$1/first" "$1/second"
      cp "$firstPath" "$1/first/first.cabal"
      cp "$secondPath" "$1/second/second.cabal"
      printf 'packages: first second\n%s\n' "$2" > "$1/cabal.project"
    }

    project one 'allow-newer: first:deepseq'
    if solve one > one.log; then
      echo "an entry for one package relaxed another" >&2
      exit 1
    fi
    grep -q 'second' one.log

    project both 'allow-newer: first:deepseq, second:deepseq'
    solve both
    project reordered 'allow-newer: second:deepseq, first:deepseq, second:deepseq'
    solve reordered
    cmp both/penance.lock reordered/penance.lock

    project unused 'allow-newer: first:deepseq, second:deepseq, first:base'
    solve unused > unused.log
    grep -q 'allow-newer `first:base` relaxes nothing' unused.log
    if (cd both && printf 'packages: first second\nallow-newer: first:deepseq, second:deepseq, first:base\n' > cabal.project &&
      repent --index-state ${lock.indexState} --check penance.lock); then
      echo "repent --check accepted changed allow-newer entries" >&2
      exit 1
    fi

    mkdir low
    cp "$strictLowPath" low/strict-low.cabal
    printf 'packages: .\nallow-newer: strict-low:deepseq\n' > low/cabal.project
    if solve low > low.log; then
      echo "allow-newer dropped a lower bound" >&2
      exit 1
    fi

    mkdir "$out"
    cp both/penance.lock *.log "$out/"
  ''
