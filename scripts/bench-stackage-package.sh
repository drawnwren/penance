#!/usr/bin/env bash
set -euo pipefail
# shellcheck source-path=SCRIPTDIR source=package-project.sh
source "$(dirname "${BASH_SOURCE[0]}")/package-project.sh"

usage() {
  cat >&2 <<'EOF'
usage: bench-stackage-package.sh [--resolver RESOLVER] [--package NAME] [--compiler-nix-name NAME] [--dry-run] [--cleanup]
       bench-stackage-package.sh RESOLVER PACKAGE

Examples:
  scripts/bench-stackage-package.sh lts-23.25 servant
  scripts/bench-stackage-package.sh --resolver nightly-2026-05-21 --package text

Downloads the version of the package that a Stackage snapshot names, makes a
project with only that package, and times Penance's plan and haskell.nix's build
of the package with its dependencies.
EOF
}

resolver="${PENANCE_STACKAGE_RESOLVER:-}"
package="${PENANCE_ST_PACKAGE:-}"
compiler_nix_name="${PENANCE_COMPILER_NIX_NAME:-}"
keep_work="${PENANCE_KEEP_STACKAGE_WORK:-1}"
build_mode="${PENANCE_STACKAGE_BUILD_MODE:-build}"

while [[ $# -gt 0 ]]; do
  case "$1" in
    --resolver) resolver="${2:?--resolver requires a value}"; shift 2 ;;
    --package) package="${2:?--package requires a value}"; shift 2 ;;
    --compiler-nix-name) compiler_nix_name="${2:?--compiler-nix-name requires a value}"; shift 2 ;;
    --dry-run) build_mode=dry-run; shift ;;
    --cleanup) keep_work=0; shift ;;
    -h | --help) usage; exit 0 ;;
    -*) echo "unknown option: $1" >&2; usage; exit 2 ;;
    *)
      if [[ -z "$resolver" ]]; then
        resolver="$1"
      elif [[ -z "$package" ]]; then
        package="$1"
      else
        echo "too many positional arguments" >&2
        usage
        exit 2
      fi
      shift
      ;;
  esac
done

if [[ -z "$resolver" || -z "$package" ]]; then usage; exit 2; fi

resolver_snapshot_url() {
  local value="$1"
  if [[ "$value" =~ ^https?:// ]]; then
    printf '%s\n' "$value"
    return
  fi

  if [[ "$value" =~ ^lts-([0-9]+)\.([0-9]+)$ ]]; then
    printf 'https://raw.githubusercontent.com/commercialhaskell/stackage-snapshots/master/lts/%s/%s.yaml\n' \
      "${BASH_REMATCH[1]}" "${BASH_REMATCH[2]}"
    return
  fi

  if [[ "$value" =~ ^nightly-([0-9]{4})-([0-9]{2})-([0-9]{2})$ ]]; then
    local year="${BASH_REMATCH[1]}"
    local month="${BASH_REMATCH[2]#0}"
    local day="${BASH_REMATCH[3]#0}"
    printf 'https://raw.githubusercontent.com/commercialhaskell/stackage-snapshots/master/nightly/%s/%s/%s.yaml\n' \
      "$year" "$month" "$day"
    return
  fi

  echo "unsupported resolver '$value'; expected lts-X.Y, nightly-YYYY-MM-DD, or an http(s) snapshot URL" >&2
  exit 2
}

# snapshot_value REGEX WHAT: the first match of the regex's group in the snapshot.
snapshot_value() {
  perl -ne 'BEGIN { $regex = shift } if (/$regex/) { print $1; exit }' "$1" "$work_dir/snapshot.yaml" | grep . || {
    printf 'Stackage resolver %s has no %s\n' "$resolver" "$2" >&2
    exit 1
  }
}

name="$(file_name "$resolver")-$(file_name "$package")"
results="$(result_dir "${PENANCE_STACKAGE_OUT_DIR:-}")"
out_link="${PENANCE_STACKAGE_OUT_LINK:-$results/result-stackage-$name}"
metrics_dir="${PENANCE_STACKAGE_BENCH_OUT:-${PENANCE_STACKAGE_OUT_DIR:-.penance/bench-results}}"
metrics="$metrics_dir/stackage-$name-$system-$timestamp.tsv"
mkdir -p "$metrics_dir"
new_project "${PENANCE_STACKAGE_WORKDIR:-/tmp/penance-stackage-$name-$timestamp}"

snapshot_url="$(resolver_snapshot_url "$resolver")"
printf 'fetching Stackage snapshot: %s\n' "$snapshot_url" >&2
curl -L --fail --silent "$snapshot_url" -o "$work_dir/snapshot.yaml"
version="$(snapshot_value "^\\s*-\\s+hackage:\\s+$package-([0-9][^@\\s]*)@" "package $package")"
compiler="$(snapshot_value '^\s*compiler:\s*(ghc-[0-9][0-9.]*)\s*$' compiler)"
# Cabal takes no fractions of a second.
index_state="$(snapshot_value '^\s*publish-time:\s*([0-9T:-]+)(?:\.[0-9]+)?Z\s*$' publish-time)Z"
if [[ -z "$compiler_nix_name" ]]; then
  version_digits="${compiler#ghc-}"
  compiler_nix_name="ghc${version_digits//./}"
fi
printf 'resolved %s in %s: %s-%s (%s, %s)\n' \
  "$package" "$resolver" "$package" "$version" "$compiler" "$compiler_nix_name" >&2

repent_compiler="ghc-$("$(dirname "${PENANCE_GHC_PKG:-$(command -v ghc-pkg)}")/ghc" --numeric-version)"
if [[ "$repent_compiler" != "$compiler" ]]; then
  printf 'repent compiler %s does not match snapshot compiler %s\n' "$repent_compiler" "$compiler" >&2
  exit 1
fi

if [[ "${PENANCE_CABAL_UPDATE:-1}" != 0 ]]; then
  echo "updating Cabal package index" >&2
  cabal update >/dev/null
fi
fetch_package "$package-$version" "$index_state"
printf 'resolver: %s\npackages:\n- ./%s\n' "$resolver" "$package_dir" >"$project_dir/stack.yaml"
write_flake "$compiler" "$compiler_nix_name" "$index_state" "$resolver"

printf 'scenario\tstatus\twall_ms\tlog\tcommand\n' >"$metrics"
# run_metric NAME COMMAND...: times a command and writes its output to a log.
run_metric() {
  local scenario="$1" log="$metrics_dir/$1-$name-$system-$timestamp.log" start status=ok
  shift
  printf 'running %s\n' "$scenario" >&2
  start="$(date +%s%3N)"
  "$@" >"$log" 2>&1 || status=failed
  printf '%s\t%s\t%s\t%s\t%s\n' "$scenario" "$status" "$(($(date +%s%3N) - start))" "$log" "$*" >>"$metrics"
  if [[ "$status" == failed ]]; then
    printf '%s failed; see %s\n' "$scenario" "$log" >&2
    exit 1
  fi
}

run_metric penance_plan_build "$nix_bin" build "path:$work_dir#penanceSurface" --no-link -L
run_metric haskell_nix_eval_closure "$nix_bin" eval --raw "path:$work_dir#buildClosure.drvPath"
if [[ "$build_mode" == dry-run ]]; then
  run_metric haskell_nix_build_closure_dry_run "$nix_bin" build --dry-run "path:$work_dir#buildClosure"
else
  run_metric haskell_nix_build_closure "$nix_bin" build "path:$work_dir#buildClosure" --out-link "$out_link" -L
  jq '{source, resolver, compiler, compilerNixName, package, counts}' "$out_link/dependency-closure.json"
  printf 'result: %s\n' "$out_link" >&2
fi

printf 'metrics: %s\n' "$metrics" >&2
if [[ "$keep_work" == 0 ]]; then
  rm -rf "$work_dir"
else
  printf 'project: %s\n' "$work_dir" >&2
fi
