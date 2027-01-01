#!/usr/bin/env bash
set -euo pipefail
# shellcheck source-path=SCRIPTDIR source=package-project.sh
source "$(dirname "${BASH_SOURCE[0]}")/package-project.sh"

usage() {
  cat >&2 <<'EOF'
usage: validate-hackage-package.sh [--index-state TIMESTAMP|HEAD] --compiler ID --compiler-nix-name NAME [--cleanup] PACKAGE_OR_PACKAGE_VERSION

Examples:
  scripts/validate-hackage-package.sh StateVar-1.2.2
  scripts/validate-hackage-package.sh --index-state HEAD colour

Downloads the package from Hackage, makes a project with only that package, and
checks that Penance and haskell.nix give it the same components.
EOF
}

index_state="${PENANCE_INDEX_STATE:-2026-02-01T00:00:00Z}"
compiler="${PENANCE_COMPILER:-}"
compiler_nix_name="${PENANCE_COMPILER_NIX_NAME:-}"
keep_work="${PENANCE_KEEP_HACKAGE_WORK:-1}"
package_spec=""

while [[ $# -gt 0 ]]; do
  case "$1" in
    --index-state) index_state="${2:?--index-state requires a value}"; shift 2 ;;
    --compiler-nix-name) compiler_nix_name="${2:?--compiler-nix-name requires a value}"; shift 2 ;;
    --compiler) compiler="${2:?--compiler requires a value}"; shift 2 ;;
    --cleanup) keep_work=0; shift ;;
    -h | --help) usage; exit 0 ;;
    -*) echo "unknown option: $1" >&2; usage; exit 2 ;;
    *)
      if [[ -n "$package_spec" ]]; then echo "only one package is supported" >&2; usage; exit 2; fi
      package_spec="$1"
      shift
      ;;
  esac
done

if [[ -z "$package_spec" ]]; then usage; exit 2; fi
if [[ -z "$compiler" || -z "$compiler_nix_name" ]]; then
  echo "--compiler and --compiler-nix-name are required" >&2
  usage
  exit 2
fi

safe_spec="$(file_name "$package_spec")"
out_link="${PENANCE_HACKAGE_OUT_LINK:-$(result_dir "${PENANCE_HACKAGE_OUT_DIR:-}")/result-hackage-$safe_spec}"
new_project "${PENANCE_HACKAGE_WORKDIR:-/tmp/penance-hackage-$safe_spec-$timestamp}"
fetch_package "$package_spec" "$index_state"
write_flake "$compiler" "$compiler_nix_name" "$index_state"

printf 'validating %s-%s in %s\n' "$package_name" "$package_version" "$work_dir" >&2
"$nix_bin" build "path:$work_dir#surfaceParity" --out-link "$out_link" -L
jq '{status, counts, compared, filter}' "$out_link/surface-parity.json"

printf 'result: %s\n' "$out_link/surface-parity.json" >&2
if [[ "$keep_work" == 0 ]]; then
  rm -rf "$work_dir"
else
  printf 'project: %s\n' "$work_dir" >&2
fi
