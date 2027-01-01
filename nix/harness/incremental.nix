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
  consumerOf = project: project.packages.consumer;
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

  # GHC's output does not depend on the earlier build either, nor does it have
  # more parts, such as a dynamic version that nothing needs.
  diff -r ${consumerOf incremental}/lib ${consumerOf clean}/lib -x package.conf.d
  diff -r ${(consumerOf incremental).iface}/lib/ghc ${(consumerOf clean).iface}/lib/ghc
  test -z "$(find ${consumerOf incremental} -name '*.so')"

  # Modules with splices keep their Core for a later build, as `Data` does here.
  # Dependents must not see it, or every body edit would rebuild them.
  show_iface() { ${(consumerOf base).seed.ghc}/bin/ghc --show-iface "$1"; }
  show_iface ${(consumerOf base).seed.objects}/Consumer/Data.hi | grep -q '^extra decls:'
  for interface in ${(consumerOf base).iface}/lib/ghc/*/Consumer/*.hi; do
    if show_iface "$interface" | grep -A 3 '^extra decls:'; then
      echo "$interface has the Core of its module" >&2
      exit 1
    fi
  done

  # The program does not keep its objects.
  if grep -rq -- -compile ${(consumerOf incremental).components."exe:report"}; then
    echo "the program refers to its objects" >&2
    exit 1
  fi

  # The unchanged module still comes from the earlier build.
  test "$(head -n 1 "$out/incremental")" = ${base.packages.producer}
  test "$(head -n 1 "$out/clean")" = ${clean.packages.producer}
''
