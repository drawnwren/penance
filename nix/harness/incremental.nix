# A build seeded by an earlier one gives what a clean build gives, and really
# reuses modules. The `after` tree changes things GHC cannot see inside Nix.
{
  pkgs,
  penanceLib,
  lockFile ? "penance.lock",
}:
let
  tree = name: ../../tests/fixtures/incremental + "/${name}";
  lockOf = name: builtins.fromJSON (builtins.readFile (tree name + "/${lockFile}"));
  projectWith =
    args:
    penanceLib.penanceProject (
      {
        src = tree "after";
        lockOverride = lockOf "after";
        hackageNix = null;
      }
      // args
    );
  clean = projectWith { };
  incremental = projectWith {
    incrementalFrom = {
      src = tree "before";
      lockOverride = lockOf "before";
    };
  };
  report = project: "${project.packages.consumer.components."exe:report"}/bin/report";
  base = incremental.incrementalBase;
in
pkgs.runCommand "penance-incremental-proof" { } ''
  mkdir "$out"
  ${report clean} > "$out/clean"
  ${report incremental} > "$out/incremental"
  ${report base} > "$out/before"

  printf '%s\n' added 'data after' 'header after' plain 'splice after' > expected
  tail -n +2 "$out/clean" | diff expected -
  tail -n +2 "$out/incremental" | diff expected -
  # Control: the earlier build has the old values, so stale reuse would show.
  test "$(grep -c before "$out/before")" = 3

  # GHC's output does not depend on the earlier build either. Only the dynamic
  # interfaces are extra: a clean build leaves them out if nothing needs them.
  cmp ${incremental.packages.consumer}/lib/*.a ${clean.packages.consumer}/lib/*.a
  diff -r -x '*.dyn_hi' ${incremental.packages.consumer.iface}/lib/ghc ${clean.packages.consumer.iface}/lib/ghc

  # The program does not keep its objects.
  if grep -rq -- -compile ${incremental.packages.consumer.components."exe:report"}; then
    echo "the program refers to its objects" >&2
    exit 1
  fi

  # The unchanged module still comes from the earlier build.
  test "$(head -n 1 "$out/incremental")" = ${base.packages.producer}
  test "$(head -n 1 "$out/clean")" = ${clean.packages.producer}
''
