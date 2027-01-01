#!/usr/bin/env bash
# seed-objects.sh OBJECTS SOURCE BUILD STORE_DIR MODULES
#
# Copies an earlier build's modules from OBJECTS to BUILD, so `ghc --make`
# recompiles only what changed. Run in the new source tree; SOURCE is the
# earlier one, MODULES lists the current modules as paths without extension,
# and the variable seedInputs lists the store paths GHC is given.
#
# GHC checks sources, flags and imported interfaces itself. This script leaves
# out the modules for which that is not enough inside Nix:
# - GHC records files it loaded, such as a library run by a splice, by path. An
#   old store path never changes, so GHC would miss that the library did.
# - Preprocessors, plugins and C imports depend on tools GHC does not record.
# - Splices and CPP can read files that GHC does not record.
set -euo pipefail
: "${seedInputs:?}"
objects="$1" source="$2" build="$3" store="$4" modules="$5"

work="$(mktemp -d)"
# The libraries GHC can load are those its package databases name. The closure of
# the inputs would be too wide: it can still contain an older build of a library.
printf '%s\n' "$seedInputs" | while IFS= read -r input; do
  printf '%s\n' "$input"
  if [ -d "$input/lib/package.conf.d" ]; then
    find -L "$input/lib/package.conf.d" -name '*.conf' -type f -exec cat {} +
  fi
done | grep -oE "$store/[0-9a-z]{32}" | sort -u > "$work/inputs"

# Interfaces that mention any other store path.
(cd "$objects" && grep -raoE --include='*.hi' --include='*.dyn_hi' --include='*.hi-boot' --include='*.dyn_hi-boot' \
  "$store/[0-9a-z]{32}" . || true) | sort -u > "$work/mentions"
awk -F: 'NR == FNR { known[$0] = 1; next }
  !($2 in known) { sub(/^\.\//, "", $1); sub(/\.(dyn_)?hi(-boot)?$/, "", $1); print $1 }' \
  "$work/inputs" "$work/mentions" | sort -u > "$work/outdated"

unsafe='-pgm|-fplugin|CApiFFI|OPTIONS_GHC.*[[:space:]]-F([[:space:]]|$)'
if ! diff -rq -x '*.hs' -x '*.lhs' -x '*.hs-boot' -x '*.lhs-boot' "$source" . > /dev/null; then
  unsafe="$unsafe|TemplateHaskell|QuasiQuotes|CPP"
fi

# All sources, those that are unsafe to reuse, and what the earlier build has.
find . -name '*.hs' -o -name '*.lhs' -o -name '*.hs-boot' | sed 's#^\./##' > "$work/sources"
(grep -rlE -e "$unsafe" --include='*.hs' --include='*.lhs' --include='*.hs-boot' . || true) | sed 's#^\./##' > "$work/unsafe"
(cd "$objects" && find . -type f \( -name '*.hi' -o -name '*.dyn_hi' -o -name '*.o' -o -name '*.dyn_o' -o -name '*-boot' -o -name '*_stub.h' \)) | sed 's#^\./##' > "$work/files"
awk -v work="$work" '
  function stem(p) { sub(/\.(l?hs|hs-boot)$/, "", p); return p }
  # Which part of a path is the source directory is not known here, so a source
  # stands for every module it could be: a/B/C.hs for a/B/C, B/C and C.
  function mark(set, p) { p = stem(p); set[p] = 1; while ((i = index(p, "/")) > 0) { p = substr(p, i + 1); set[p] = 1 } }
  FILENAME == work "/sources" { mark(source, $0); next }
  FILENAME == work "/unsafe" { mark(bad, $0); anybad = 1; next }
  FILENAME == work "/outdated" { bad[$0] = 1; next }
  FILENAME == work "/files" { m = $0; sub(/(_stub\.h|\.(dyn_)?(hi|o)(-boot)?)$/, "", m); files[m] = files[m] $0 "\n"; if ($0 == m ".hi") has[m] = 1; next }
  $0 == "" { next }
  { total++ }
  !($0 in has) || ($0 in bad) { next }
  # Main can live in any file.
  $0 == "Main" ? anybad : !($0 in source) { next }
  { reused++; printf "%s", files[$0] > (work "/copy") }
  END { printf "penance: offered GHC %d of %d modules from the earlier build\n", reused, total }
' "$work/sources" "$work/unsafe" "$work/outdated" "$work/files" "$modules"
if [ -s "$work/copy" ]; then
  # Keep the times: GHC recompiles if an object is older than its interface.
  mkdir -p "$build"; build="$(cd "$build" && pwd)"
  # Made first, since `cp` would give them the read-only modes of the store.
  # Lines, not words: a module name can contain a quote.
  (cd "$build" && xargs -d '\n' dirname -- < "$work/copy" | sort -u | xargs -d '\n' mkdir -p --)
  (cd "$objects" && xargs -d '\n' cp --parents --preserve=timestamps -t "$build" -- < "$work/copy")
  chmod -R u+w "$build"
fi
rm -rf "$work"
