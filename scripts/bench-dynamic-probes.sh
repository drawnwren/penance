#!/usr/bin/env bash
# Checks the Nix features that module mode and early cutoff rely on: derivations that
# emit derivations, builds that add paths to the store, content-addressed outputs that
# stop a rebuild, and builds that give the same bytes each time.
set -euo pipefail

nix() {
  command "${PENANCE_NIX_BIN:-nix}" \
    --extra-experimental-features "nix-command flakes ca-derivations dynamic-derivations recursive-nix wasm-builtin" \
    --option system-features "recursive-nix apple-virt benchmark big-parallel nixos-test" \
    "$@"
}

flake="$(cd "${PENANCE_DYNAMIC_PROBES_FLAKE:-$PWD}" && pwd -P)" || {
  echo "bench-dynamic-probes requires a local flake path" >&2
  exit 1
}
stamp="$(date -u +%Y%m%dT%H%M%SZ)"
out="${PENANCE_DYNAMIC_PROBES_OUT:-$flake/.penance/bench-results/dynamic-probes/$stamp}"
mkdir -p "$out/logs"
work="$(cd "$(mktemp -d "${TMPDIR:-/tmp}/penance-dynamic-probes.XXXXXX")" && pwd -P)"
trap 'rm -rf "$work"' EXIT

fail() {
  printf '%s\n' "$1" >&2
  exit 1
}

now_ms() { date +%s%3N; }

# passed PROBE: records a probe, which took all the time since the one before it.
printf 'scenario\tstatus\twall_ms\n' >"$out/metrics.tsv"
probe_start="$(now_ms)"
passed() {
  printf '%s\tok\t%s\n' "$1" "$(($(now_ms) - probe_start))" >>"$out/metrics.tsv"
  printf 'ok: %s\n' "$1" >&2
  probe_start="$(now_ms)"
}

# build LOG INSTALLABLE: prints the output path.
build() {
  nix build "$2" --print-out-paths --no-link -L 2>"$out/logs/$1.log" | tail -n 1 | grep . ||
    fail "could not build $2; see $out/logs/$1.log"
}

# builds_nothing LOG INSTALLABLE: for what was just built.
builds_nothing() {
  build "$1" "$2" >/dev/null
  if grep -q "building '" "$out/logs/$1.log"; then fail "building $2 again ran derivations; see $out/logs/$1.log"; fi
}

# build_fails LOG INSTALLABLE
build_fails() {
  if nix build "$2" --no-link -L >"$out/logs/$1.log" 2>&1; then fail "$2 was built, but must not be"; fi
}

# ran LOG COUNT NAME...: derivations with these names were built so many times.
ran() {
  local log="$1" expected="$2" name actual
  shift 2
  for name in "$@"; do
    actual="$({ grep -Eo "building '/nix/store/[0-9a-z]{32}-$name\\.drv'" "$out/logs/$log.log" || true; } | sort -u | wc -l)"
    [[ "$actual" -eq "$expected" ]] || fail "expected $expected builds of $name in $out/logs/$log.log, saw $((actual))"
  done
}

# shown DERIVATION: the derivation without the hashes in its store paths.
shown() {
  nix derivation show "$1" | sed -E 's#/nix/store/[0-9a-z]{32}-[A-Za-z0-9._+?=-]+#<store-path>#g'
}

# differ A B MESSAGE
differ() { if cmp -s "$1" "$2"; then fail "$3"; fi; }

# Edits happen here, so that the caller's tree stays as it is.
copy="$work/flake"
mkdir "$copy"
tar -C "$flake" --exclude=./.git --exclude=./.penance --exclude=./.direnv --exclude=bench-results \
  --exclude=target --exclude=dist-newstyle --exclude=./result --exclude='./result-*' -cf - . |
  tar -C "$copy" -xf -
chmod -R u+w "$copy"

{
  nix --version
  nix config show experimental-features
  nix config show system-features
  printf 'sandbox: %s\n' "$(nix config show sandbox)"
} >"$out/nix.txt"
for feature in ca-derivations dynamic-derivations recursive-nix; do
  grep -q "$feature" "$out/nix.txt" || fail "Nix does not have the feature $feature"
done
[[ "$(nix eval --expr 'builtins ? outputOf')" == true ]] || fail "Nix has no builtins.outputOf"
passed features

for target in penanceBenchViaLock penanceSimpleLibViaLock penanceLockExternalViaLock; do
  nix eval --option allow-import-from-derivation false --raw "path:$flake#$target.drvPath" >/dev/null
done
passed no-import-from-derivation

build consumer "path:$flake#penanceProbePlannerConsumer" >/dev/null
derivation="$(nix eval --raw "path:$flake#penanceProbePlanner.drvPath")"
build consumer-chain "$derivation^out^out" >/dev/null
builds_nothing consumer-again "path:$flake#penanceProbePlannerConsumer"
emitted="$(build planner "path:$flake#penanceProbePlanner")"
build_fails planner-corrupt "path:$flake#penanceProbePlannerCorrupt"
passed emitted-derivation

printf 'determinism %s\n' "$stamp" >"$copy/tests/probes/determinism-salt.txt"
for planner in penanceProbePlannerDeterminismA penanceProbePlannerDeterminismB \
  penanceProbePlannerDeterminismBadA penanceProbePlannerDeterminismBadB; do
  path="$(build "$planner" "path:$copy#$planner")"
  shown "$path" >"$out/$planner.json"
done
cmp "$out/penanceProbePlannerDeterminismA.json" "$out/penanceProbePlannerDeterminismB.json"
differ "$out/penanceProbePlannerDeterminismBadA.json" "$out/penanceProbePlannerDeterminismBadB.json" "the check of the planner's determinism accepts a difference"
passed planner-determinism

consumer="$(build add-path-consumer "path:$flake#penanceAddPathConsumer")"
cmp "$consumer/payload.txt" "$flake/tests/probes/add-path-payload.txt"
add_planner="$(nix eval --raw "path:$flake#penanceAddPathPlanner.drvPath")"
build add-path-chain "$add_planner^out^out" >/dev/null
builds_nothing add-path-again "path:$flake#penanceAddPathConsumer"
add_emitted="$(build add-path-planner "path:$flake#penanceAddPathPlanner")"
nix derivation show "$add_emitted" >"$out/add-path-child.json"
grep -q penance-added-source.txt "$out/add-path-child.json"
[[ "$(grep -Eo '"[0-9a-z]{32}-penance-add-path-planner\.drv"' "$out/add-path-child.json" | wc -l)" -eq 1 ]]
passed add-path

printf 'hello dynamic child edited %s\n' "$stamp" >"$copy/tests/probes/planner-payload.txt"
printf 'hello recursive add-path edited %s\n' "$stamp" >"$copy/tests/probes/add-path-payload.txt"
edited="$(build planner-edited "path:$copy#penanceProbePlanner")"
[[ "$edited" != "$emitted" ]] || fail "an edit of the planner's input did not change the derivation it emits"
edited="$(build add-path-planner-edited "path:$copy#penanceAddPathPlanner")"
[[ "$edited" != "$add_emitted" ]] || fail "an edit of the added file did not change the emitted derivation"
passed edited-input

toy="$copy/tests/probes/ca-cutoff-toy/A.toy"
build toy "path:$flake#penanceCaCutoffToy" >/dev/null
builds_nothing toy-again "path:$flake#penanceCaCutoffToy"
printf 'module A\ndecl: value :: Int\nbody: value = 1\ncomment: body edit %s\n' "$stamp" >"$toy"
build toy-body "path:$copy#penanceCaCutoffToy" >/dev/null
ran toy-body 1 penance-ca-toy-A penance-ca-toy-link
ran toy-body 0 penance-ca-toy-B penance-ca-toy-C
printf 'module A\ndecl: value_%s :: Integer\nbody: value = 1\ncomment: declaration edit\n' "$stamp" >"$toy"
build toy-declaration "path:$copy#penanceCaCutoffToy" >/dev/null
ran toy-declaration 1 penance-ca-toy-A penance-ca-toy-B penance-ca-toy-C penance-ca-toy-link
passed cutoff-toy

# Nix does not compare a second build of a content-addressed output. A copy with one
# more variable is another derivation, which it has to build.
interfaces() { (cd "$1" && find . -name '*.hi' -type f -exec sha256sum {} + | sort -k 2); }
build interfaces "path:$flake#penanceBenchLibViaLock^iface" >/dev/null
library="$(nix eval --raw "path:$flake#penanceBenchLibViaLock.drvPath")"
for run in 1 2 3 4 5; do
  again="$(nix derivation show "$library" |
    jq --arg run "$stamp-$run" '(.derivations // .) | to_entries[0].value | .env.PENANCE_REBUILD = $run' |
    nix derivation add)"
  path="$(build "interfaces-$run" "$again^iface")"
  ran "interfaces-$run" 1 "$(basename "${again#/nix/store/*-}" .drv)"
  interfaces "$path" >"$out/interfaces-$run.sha256"
  grep -q Bench/Model.hi "$out/interfaces-$run.sha256"
  cmp "$out/interfaces-1.sha256" "$out/interfaces-$run.sha256"
done
passed interface-determinism

project="$copy/tests/bench/vs-haskell-nix/project"
program="penance-penance-bench-exe-penance-bench"
# A program that is only Main compiles and links in one derivation. A second module
# gives it a compile derivation, which body edits must not rebuild.
printf 'module Extra where\n' >"$project/app/Extra.hs"
perl -0pi -e 's/(\nexecutable .*?\n)(\s+)(main-is:)/$1$2other-modules: Extra\n$2$3/s' "$project/penance-bench.cabal"
grep -q 'other-modules: Extra' "$project/penance-bench.cabal"
build cutoff "path:$copy#penanceBenchViaLock" >/dev/null
builds_nothing cutoff-again "path:$copy#penanceBenchViaLock"
perl -pi -e "s#    Users -> \"/users\"#    Users -> \"/people-$stamp\"#" "$project/src/Bench/Route.hs"
path="$(build cutoff-body "path:$copy#penanceBenchViaLock")"
"$path/bin/penance-bench" | grep -q "/people-$stamp" || fail "the program does not have the edit"
ran cutoff-body 1 penance-penance-bench-lib "$program"
ran cutoff-body 0 "$program-compile"
perl -pi -e "s/^module Bench\\.App \\(runApp\\)/module Bench.App (runApp, version$stamp)/" "$project/src/Bench/App.hs"
printf '\nversion%s :: String\nversion%s = "%s"\n' "$stamp" "$stamp" "$stamp" >>"$project/src/Bench/App.hs"
build cutoff-export "path:$copy#penanceBenchViaLock" >/dev/null
ran cutoff-export 1 penance-penance-bench-lib "$program-compile" "$program"
passed interface-cutoff

lock="$copy/tests/fixtures/lock-external/penance.lock"
jq '(.externalUnits[] | select(.source == "hackage") | .sdist.sha256) = "sha256-AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA="' \
  "$lock" >"$work/lock"
mv "$work/lock" "$lock"
build_fails corrupt-sdist "path:$copy#penanceLockExternalViaLock"
grep -q 'hash mismatch' "$out/logs/corrupt-sdist.log"
passed corrupt-sdist

printf 'wrote %s\n' "$out/metrics.tsv" >&2
