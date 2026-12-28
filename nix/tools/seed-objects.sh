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

reused=0 total=0
while IFS= read -r module; do
  test -n "$module" || continue
  total=$((total + 1))
  test -f "$objects/$module.hi" || continue
  if grep -Fxq -- "$module" "$work/outdated"; then continue; fi
  # Main can live in any file, so look for it by module name only here.
  if [ "$module" = Main ]; then
    sources="$(find . -name '*.hs' -o -name '*.lhs')"
  else
    sources="$(find . -path "*/$module.hs" -o -path "*/$module.lhs" -o -path "*/$module.hs-boot")"
  fi
  if [ -z "$sources" ] || printf '%s\n' "$sources" | tr '\n' '\0' | xargs -0 grep -qE -e "$unsafe"; then continue; fi
  mkdir -p "$build/$(dirname "$module")"
  for extension in hi dyn_hi o dyn_o hi-boot dyn_hi-boot o-boot dyn_o-boot; do
    if [ -f "$objects/$module.$extension" ]; then
      # Keep the times: GHC recompiles if an object is older than its interface.
      cp --preserve=timestamps "$objects/$module.$extension" "$build/$module.$extension"
      chmod u+w "$build/$module.$extension"
    fi
  done
  reused=$((reused + 1))
done < "$modules"
echo "penance: offered GHC $reused of $total modules from the earlier build"
rm -rf "$work"
