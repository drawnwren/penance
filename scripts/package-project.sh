# shellcheck shell=bash
# Makes a project with one package from Hackage, and a flake that builds it with
# Penance and haskell.nix. For validate-hackage-package.sh and
# bench-stackage-package.sh, which source this file.

# Evaluating penance needs builtins.wasm.
export NIX_CONFIG="extra-experimental-features = wasm-builtin ca-derivations
${NIX_CONFIG:-}"

repo_root="${PENANCE_REPO:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
nix_bin="${PENANCE_NIX_BIN:-nix}"
system="${PENANCE_SYSTEM:-$("$nix_bin" eval --raw --impure --expr builtins.currentSystem)}"
# shellcheck disable=SC2034 # The scripts that source this use it.
timestamp="$(date -u +%Y%m%dT%H%M%SZ)"

# A text as part of a file name.
file_name() { printf '%s' "$1" | tr -c 'A-Za-z0-9._-' '-'; }

# The directory for results: the given one, or else the current directory.
result_dir() {
  local directory="${1:-$(pwd -P)}"
  case "$directory" in
    /nix/store/*) directory="${TMPDIR:-/tmp}" ;;
  esac
  mkdir -p "$directory"
  printf '%s' "$directory"
}

# new_project DIR: sets `work_dir` and `project_dir`, and empties them.
new_project() {
  work_dir="$1"
  project_dir="$work_dir/project"
  rm -rf "$work_dir"
  mkdir -p "$project_dir"
}

# fetch_package SPEC INDEX_STATE: unpacks a package into the project, and sets
# `package_name`, `package_version` and `package_dir`.
fetch_package() {
  printf 'fetching Hackage source: %s\n' "$1" >&2
  cabal get "$1" --index-state="$2" --destdir="$project_dir" >/dev/null
  package_dir="$(cd "$project_dir" && echo *)"
  package_name="${package_dir%-*}"
  package_version="${package_dir##*-}"
  if [[ ! -f "$project_dir/$package_dir/$package_name.cabal" ]]; then
    printf 'cabal get %s did not unpack one package, but: %s\n' "$1" "$package_dir" >&2
    exit 1
  fi
}

# write_flake COMPILER COMPILER_NIX_NAME INDEX_STATE [RESOLVER]: locks the project
# and writes the flake.
write_flake() {
  printf 'packages: ./%s\nindex-state: %s\n' "$package_dir" "$3" >"$project_dir/cabal.project"
  "${PENANCE_REPENT_BIN:-repent}" \
    --project "$project_dir" \
    --compiler "$1" \
    --ghc-pkg "${PENANCE_GHC_PKG:-ghc-pkg}" \
    --index-state "$3" \
    --out "$project_dir/penance.lock" \
    --hackage-nix-dir "$project_dir/nix/penance-hackage"

  jq -n \
    --arg system "$system" --arg name "$package_name" --arg version "$package_version" \
    --arg compiler "$1" --arg compilerNixName "$2" --arg indexState "$3" --arg resolver "${4:-}" \
    '$ARGS.named | .resolver |= if . == "" then null else . end' >"$work_dir/arguments.json"
  cat >"$work_dir/flake.nix" <<EOF
{
  inputs.penance.url = $(jq -n --arg url "path:$repo_root" '$url');
  outputs =
    { self, penance }:
    import (penance + "/nix/harness/package-comparison.nix") {
      inherit penance;
      directory = ./.;
    };
}
EOF
}
