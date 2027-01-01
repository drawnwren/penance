#!/usr/bin/env bash
# Times developer workflows through Penance's public API, against haskell.nix
# and plain cabal. See docs/BENCHMARKS.md, "Workflow benchmark".
set -euo pipefail

# Evaluating penance needs builtins.wasm.
export NIX_CONFIG="extra-experimental-features = wasm-builtin ca-derivations
${NIX_CONFIG:-}"

usage() {
  cat <<'EOF'
usage: bench-workflows.sh [options]

  --repeat N                 timed repeats per scenario (default: 3)
  --backends A,B             penance, haskell-nix, cabal
                             (default: penance,haskell-nix,cabal)
  --scenarios A,B            default: every scenario
  --out-dir DIR              default: .penance/bench-results/workflows
  --require-penance-faster   fail unless the default penance backend beats
                             haskell.nix on the median of every gated scenario
  --keep-work                keep the scratch projects
  --list                     print the scenarios and exit

Every repeat applies an edit with a fresh salt, so no repeat can be answered
from the store. A repeat that should build but builds nothing is a failure.
EOF
}

all_scenarios=(cold-local no-op body-leaf body-hub export-leaf export-hub type-error add-dependency flip-flag shell)
# Scenarios where both Nix backends do comparable work.
gated_scenarios=(cold-local no-op body-leaf body-hub export-leaf export-hub type-error)

describe() {
  case "$1" in
    cold-local) echo "every local module changed; dependencies already built" ;;
    no-op) echo "nothing changed" ;;
    body-leaf) echo "function body edit in a module nothing else imports" ;;
    body-hub) echo "function body edit in the most-imported module" ;;
    export-leaf) echo "new export in a module only Main's package can see" ;;
    export-hub) echo "new export in the most-imported module" ;;
    type-error) echo "time until a type error in the leaf module is reported" ;;
    add-dependency) echo "add a compiler-bundled dependency, relock, build" ;;
    flip-flag) echo "toggle a Cabal flag, relock, build" ;;
    shell) echo "enter the development shell after a Cabal file change" ;;
  esac
}

repeat=3
backends=penance,haskell-nix,cabal
scenarios="$(IFS=,; echo "${all_scenarios[*]}")"
out_root="${PENANCE_WORKFLOW_BENCH_OUT:-.penance/bench-results/workflows}"
require_faster=0
keep_work=0

while [[ $# -gt 0 ]]; do
  case "$1" in
    --repeat) repeat="${2:?--repeat requires a value}"; shift 2 ;;
    --backends) backends="${2:?--backends requires a value}"; shift 2 ;;
    --scenarios) scenarios="${2:?--scenarios requires a value}"; shift 2 ;;
    --out-dir) out_root="${2:?--out-dir requires a value}"; shift 2 ;;
    --require-penance-faster) require_faster=1; shift ;;
    --keep-work) keep_work=1; shift ;;
    --list)
      for scenario in "${all_scenarios[@]}"; do
        printf '%-15s %s\n' "$scenario" "$(describe "$scenario")"
      done
      exit 0
      ;;
    -h | --help) usage; exit 0 ;;
    *) echo "unknown option: $1" >&2; usage >&2; exit 2 ;;
  esac
done

[[ "$repeat" =~ ^[1-9][0-9]*$ ]] || { echo "--repeat must be a positive integer" >&2; exit 2; }
IFS=, read -r -a backend_list <<<"$backends"
IFS=, read -r -a scenario_list <<<"$scenarios"
for backend in "${backend_list[@]}"; do
  case "$backend" in
    penance | haskell-nix | cabal) ;;
    *) echo "unknown backend: $backend" >&2; exit 2 ;;
  esac
done
for scenario in "${scenario_list[@]}"; do
  [[ -n "$(describe "$scenario")" ]] || { echo "unknown scenario: $scenario" >&2; exit 2; }
done
if [[ "$require_faster" == 1 ]] && ! [[ ",$backends," == *,penance,* && ",$backends," == *,haskell-nix,* ]]; then
  echo "--require-penance-faster needs the penance and haskell-nix backends" >&2
  exit 2
fi

nix_bin="${PENANCE_NIX_BIN:-nix}"
repo="$(cd "${PENANCE_REPO:-.}" && pwd -P)"
fixture="$repo/tests/bench/workflows"
[[ -f "$fixture/flake.nix" ]] || { echo "workflow fixture not found under $repo; set PENANCE_REPO" >&2; exit 2; }

system="$("$nix_bin" eval --raw --impure --expr builtins.currentSystem)"
stamp="$(date -u +%Y%m%dT%H%M%SZ)"
mkdir -p "$out_root/$system-$stamp/logs"
out_dir="$(cd "$out_root/$system-$stamp" && pwd -P)"
metrics="$out_dir/metrics.tsv"
work="$(mktemp -d "${TMPDIR:-/tmp}/penance-workflows.XXXXXX")"
work="$(cd "$work" && pwd -P)"
cleanup() {
  if [[ "$keep_work" == 1 ]]; then echo "kept $work" >&2; return; fi
  chmod -R u+w "$work"
  rm -rf "$work"
}
trap cleanup EXIT

printf 'scenario\tbackend\trepeat\tstatus\teval_ms\tbuild_ms\ttotal_ms\tbuilt\tlog\n' >"$metrics"

# One snapshot of the checkout, so editing it mid-run cannot change a result.
mkdir "$work/checkout"
tar -C "$repo" --exclude=./.git --exclude=./.penance --exclude=./.direnv \
  --exclude=dist-newstyle --exclude='./result' --exclude='./result-*' -cf - . |
  tar -C "$work/checkout" -xf -
for backend in "${backend_list[@]}"; do
  mkdir -p "$work/$backend"
  cp "$fixture/flake.nix" "$work/$backend/"
  cp -R "$fixture/project" "$work/$backend/project"
  chmod -R u+w "$work/$backend"
done

now_ms() { date +%s%3N; }

flake_args=(--override-input penance "path:$work/checkout" --no-write-lock-file)

salt_counter=0
salt=""
fresh_salt() {
  salt_counter=$((salt_counter + 1))
  salt="$(now_ms)x$salt_counter"
}

leaf=server/src/Workflow/Server/M20.hs
hub=core/src/Workflow/Core/M01.hs

body_edit() {
  # The salt feeds the module's default record, so generated code changes.
  perl -pi -e 's/"bench-salt-[0-9a-z]*"/"bench-salt-'"$salt"'"/' "$1"
  grep -q "bench-salt-$salt" "$1"
}

export_edit() {
  printf '\nbenchExport%s :: Int\nbenchExport%s = 1\n' "$salt" "$salt" >>"$1"
}

# A salted synopsis makes every relock and haskell.nix plan fresh, even when the
# dependency or flag returns to an earlier value.
synopsis_edit() {
  local file="$1/server/workflow-server.cabal"
  perl -0pi -e "s/\\nsynopsis: [^\\n]*//; s/\\nversion:/\\nsynopsis: bench $salt\\nversion:/" "$file"
  grep -q "synopsis: bench $salt" "$file"
}

# Edits the project under $1. Must change something for every scenario but no-op.
apply_edit() {
  local project="$1" scenario="$2" n="$3" file
  case "$scenario" in
    no-op) ;;
    cold-local)
      while IFS= read -r file; do export_edit "$file"; done < <(find "$project"/*/src -name '*.hs')
      printf '\n-- %s\n' "$salt" >>"$project/server/app/Main.hs"
      ;;
    body-leaf) body_edit "$project/$leaf" ;;
    body-hub) body_edit "$project/$hub" ;;
    export-leaf) export_edit "$project/$leaf" ;;
    export-hub) export_edit "$project/$hub" ;;
    type-error)
      cp "$project/$leaf" "$work/leaf.orig"
      printf '\nbenchBroken%s :: Int\nbenchBroken%s = "not an int"\n' "$salt" "$salt" >>"$project/$leaf"
      ;;
    add-dependency)
      # Alternates so that every repeat really changes the package.
      if [[ $((n % 2)) == 1 ]]; then
        perl -0pi -e 's/(\nlibrary\n.*?build-depends:\n)/$1    process,\n/s' "$project/server/workflow-server.cabal"
      else
        perl -0pi -e 's/\n    process,\n/\n/' "$project/server/workflow-server.cabal"
      fi
      synopsis_edit "$project"
      body_edit "$project/$leaf"
      ;;
    flip-flag)
      if grep -q '+verbose' "$project/cabal.project"; then
        perl -0pi -e 's/\npackage workflow-server\n  flags: \+verbose\n//' "$project/cabal.project"
      else
        printf '\npackage workflow-server\n  flags: +verbose\n' >>"$project/cabal.project"
      fi
      synopsis_edit "$project"
      body_edit "$project/$leaf"
      ;;
    shell) synopsis_edit "$project" ;;
  esac
}

undo_edit() {
  case "$2" in type-error) cp "$work/leaf.orig" "$1/$leaf" ;; esac
}

needs_relock() {
  case "$1" in add-dependency | flip-flag) return 0 ;; *) return 1 ;; esac
}

# run_nix BACKEND SCENARIO LOG: sets eval_ms, build_ms, built and status.
run_nix() {
  local backend="$1" scenario="$2" log="$3" ref start middle end drv
  ref="path:$work/$backend#packages.$system.$backend"
  eval_ms=0 build_ms=0 built=0 status=0
  start="$(now_ms)"
  if [[ "$backend" == penance* ]] && needs_relock "$scenario"; then
    (cd "$work/$backend/project" && PENANCE_INDEX_STATE=2026-02-01T00:00:00Z "$repent_bin" \
      --compiler ghc-9.12.3 --ghc-pkg "$ghc_pkg") >>"$log" 2>&1 || { status=1; return; }
  fi
  if [[ "$scenario" == shell ]]; then
    "$nix_bin" develop "path:$work/$backend#devShells.$system.$backend" "${flake_args[@]}" \
      -c true >>"$log" 2>&1 || status=1
    build_ms=$(($(now_ms) - start))
    return
  fi
  # Eval includes relocking and, for haskell.nix, import from derivation.
  drv="$("$nix_bin" eval --raw "$ref.drvPath" "${flake_args[@]}" 2>>"$log")" || { status=1; return; }
  middle="$(now_ms)"
  "$nix_bin" build "$drv^out" --no-link -L >>"$log" 2>&1 || status=1
  end="$(now_ms)"
  eval_ms=$((middle - start))
  build_ms=$((end - middle))
  # Without a tty Nix prints one such line per derivation it builds.
  built="$(grep -c "^building '" "$log" || true)"
}

run_cabal() {
  local scenario="$1" log="$2" start
  eval_ms=0 build_ms=0 built=0 status=0
  # Times cabal inside an already open shell, as a developer would run it.
  start="$(now_ms)"
  (cd "$work/cabal/project" && env PATH="$cabal_path:$PATH" CABAL_DIR="$work/cabal-dir" \
    GHC_ENVIRONMENT=- cabal build -O0 exe:workflow-server) >>"$log" 2>&1 || status=1
  build_ms=$(($(now_ms) - start))
  built="$(grep -c '\] Compiling' "$log" || true)"
}

setup_cabal() {
  local out
  "$nix_bin" build "path:$work/cabal#devShells.$system.penance" "${flake_args[@]}" --no-link \
    >"$out_dir/logs/setup-cabal-shell.log" 2>&1 || { cat "$out_dir/logs/setup-cabal-shell.log" >&2; exit 1; }
  # shellcheck disable=SC2016 # expanded inside the shell
  out="$("$nix_bin" develop "path:$work/cabal#devShells.$system.penance" "${flake_args[@]}" \
    -c bash -c 'printf "path=%s\n" "$PATH"' 2>>"$out_dir/logs/setup-cabal-shell.log")"
  cabal_path="$(sed -n 's/^path=//p' <<<"$out")"
  mkdir -p "$work/cabal-dir"
  echo "active-repositories: none" >"$work/cabal-dir/config"
}

repent_bin=""
ghc_pkg=""
setup_repent() {
  repent_bin="$("$nix_bin" build "path:$work/checkout#repent" --no-link --print-out-paths)/bin/repent"
  # shellcheck disable=SC2016 # expanded inside the shell
  ghc_pkg="$("$nix_bin" develop "path:$work/$1#devShells.$system.penance" "${flake_args[@]}" \
    -c bash -c 'printf "%s" "${PENANCE_GHC_PKG:-$(command -v ghc-pkg)}"' 2>"$out_dir/logs/setup-repent.log")"
}

run_backend() {
  if [[ "$1" == cabal ]]; then run_cabal "$2" "$3"; else run_nix "$1" "$2" "$3"; fi
}

failures=0
for backend in "${backend_list[@]}"; do
  echo "preparing $backend (untimed: builds dependencies)" >&2
  if [[ "$backend" == cabal ]]; then setup_cabal; fi
  if [[ "$backend" == penance* && -z "$repent_bin" ]]; then setup_repent "$backend"; fi
  log="$out_dir/logs/warmup-$backend.log"
  run_backend "$backend" warmup "$log"
  if [[ "$status" != 0 ]]; then
    tail -n 30 "$log" >&2
    echo "warm-up failed for $backend; see $log" >&2
    exit 1
  fi
  # The first shell also builds tools such as cabal-install.
  if [[ "$backend" != cabal && ",$scenarios," == *,shell,* ]]; then
    log="$out_dir/logs/warmup-shell-$backend.log"
    run_backend "$backend" shell "$log"
    if [[ "$status" != 0 ]]; then
      tail -n 30 "$log" >&2
      echo "shell warm-up failed for $backend; see $log" >&2
      exit 1
    fi
  fi
done

for scenario in "${scenario_list[@]}"; do
  for ((n = 1; n <= repeat; n++)); do
    # Rotate the order so no backend always runs on the coldest machine.
    for ((i = 0; i < ${#backend_list[@]}; i++)); do
      backend="${backend_list[$(((i + n - 1) % ${#backend_list[@]}))]}"
      # Plain cabal has no separate shell to build.
      if [[ "$backend" == cabal && "$scenario" == shell ]]; then continue; fi
      log="$out_dir/logs/$scenario-$backend-r$n.log"
      project="$work/$backend/project"
      fresh_salt
      apply_edit "$project" "$scenario" "$n"
      if [[ "$backend" == cabal && "$scenario" == cold-local ]]; then rm -rf "$project/dist-newstyle"; fi
      run_backend "$backend" "$scenario" "$log"
      undo_edit "$project" "$scenario"

      result=ok
      case "$scenario" in
        type-error)
          # Must fail, and for the injected reason.
          if [[ "$status" == 0 ]] || ! grep -q "benchBroken$salt" "$log"; then result=failed; fi
          ;;
        no-op) if [[ "$status" != 0 || "$built" != 0 ]]; then result=failed; fi ;;
        shell) if [[ "$status" != 0 ]]; then result=failed; fi ;;
        *) if [[ "$status" != 0 || "$built" == 0 ]]; then result=failed; fi ;;
      esac
      if [[ "$result" == failed ]]; then failures=$((failures + 1)); fi
      printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "$scenario" "$backend" "$n" "$result" \
        "$eval_ms" "$build_ms" "$((eval_ms + build_ms))" "$built" "logs/${log##*/}" >>"$metrics"
      echo "$scenario $backend r$n: $result $((eval_ms + build_ms))ms (built $built)" >&2
    done
  done
done

# median COLUMN SCENARIO BACKEND, over successful repeats only
median() {
  awk -F '\t' -v c="$1" -v s="$2" -v b="$3" '$1 == s && $2 == b && $4 == "ok" { print $c }' "$metrics" |
    sort -n | awk '{ v[NR] = $1 } END { if (NR) print int((v[int((NR + 1) / 2)] + v[int((NR + 2) / 2)]) / 2); else print "-" }'
}

summary="$out_dir/summary.md"
{
  echo "# Workflow benchmark"
  echo
  echo "- system: $system, $(getconf _NPROCESSORS_ONLN) CPUs"
  echo "- date: $stamp"
  echo "- nix: $("$nix_bin" --version)"
  echo "- penance: $(git -C "$repo" describe --always --dirty 2>/dev/null || echo unknown)"
  echo "- repeats: $repeat; cells are median total (evaluation + build), then units built"
  echo "- units are derivations for the Nix backends and modules for cabal"
  echo
  printf '| Scenario |'; printf ' %s |' "${backend_list[@]}"; echo
  printf '|---|'; printf '%s' "${backend_list[@]/*/---:|}"; echo
  for scenario in "${scenario_list[@]}"; do
    printf '| %s |' "$scenario"
    for backend in "${backend_list[@]}"; do
      total="$(median 7 "$scenario" "$backend")"
      if [[ "$total" == - ]]; then
        printf ' - |'
      else
        awk -v t="$total" -v e="$(median 5 "$scenario" "$backend")" -v b="$(median 6 "$scenario" "$backend")" \
          -v n="$(median 8 "$scenario" "$backend")" \
          'BEGIN { if (e > 0) printf " %.2fs (%.2f + %.2f), %d |", t/1000, e/1000, b/1000, n; else printf " %.2fs, %d |", t/1000, n }'
      fi
    done
    echo
  done
} >"$summary"

speed_failures=0
if [[ "$require_faster" == 1 ]]; then
  for scenario in "${scenario_list[@]}"; do
    [[ " ${gated_scenarios[*]} " == *" $scenario "* ]] || continue
    ours="$(median 7 "$scenario" penance)"
    theirs="$(median 7 "$scenario" haskell-nix)"
    if [[ "$ours" == - || "$theirs" == - || "$ours" -ge "$theirs" ]]; then
      speed_failures=$((speed_failures + 1))
      echo "speed gate: $scenario penance ${ours}ms vs haskell.nix ${theirs}ms" | tee -a "$summary" >&2
    fi
  done
fi

cat "$summary"
echo "wrote $metrics" >&2
if [[ "$failures" != 0 ]]; then echo "$failures failed measurement(s)" >&2; fi
[[ "$failures" == 0 && "$speed_failures" == 0 ]]
