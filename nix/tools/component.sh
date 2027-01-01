# shellcheck shell=bash
# Steps that the builders of a component share. `nix/component.nix` fills the
# arrays they read, and they run in the component's sources, next to `../build`
# and `../foreign-build`.

# append_lines ARRAY FILE [PREFIX]: adds each line of FILE to ARRAY.
append_lines() {
  local -n appended_to="$1"
  local line
  while IFS= read -r line; do
    appended_to+=("${3:-}$line")
  done < "$2"
}

# find_sources PATH...: sets `found_sources` to the file of each module, from the
# first of `source_dirs` that has it.
find_sources() {
  local path directory candidate
  found_sources=()
  for path in "$@"; do
    for directory in "${source_dirs[@]}"; do
      for candidate in "$directory/$path" "$directory/${path%.hs}.lhs" "$directory/${path%.hs}.hsig"; do
        if [ -f "$candidate" ]; then
          found_sources+=("$candidate")
          continue 3
        fi
      done
    done
    echo "penanceProject: no source found for $path" >&2
    exit 1
  done
}

# Compiles `foreign_sources` to `../foreign-build`. GHC passes each to the right
# compiler, with the headers of the packages the component uses. It writes the
# `_stub.h` files of `foreign export` to `../build`, so that must be done.
compile_foreign() {
  local source cmm_sources=() other_sources=()
  local flags=("${common_flags[@]}" -fPIC -fexternal-dynamic-refs -I../build -odir ../foreign-build)
  for source in "${foreign_sources[@]}"; do
    if [ ! -f "$source" ]; then
      echo "penanceProject: no source file $source" >&2
      exit 1
    fi
    case "$source" in
      *.cmm) cmm_sources+=("$source") ;;
      *) other_sources+=("$source") ;;
    esac
  done
  if [ "${#other_sources[@]}" -gt 0 ]; then
    ghc -c "${flags[@]}" "${foreign_flags[@]}" "${other_sources[@]}"
  fi
  if [ "${#cmm_sources[@]}" -gt 0 ]; then
    ghc -c "${flags[@]}" "${cmm_flags[@]}" "${cmm_sources[@]}"
  fi
  if [ "$(find ../foreign-build -name '*.o' -type f | wc -l)" != "${#foreign_sources[@]}" ]; then
    echo "penanceProject: two of these would have the same object file: ${foreign_sources[*]}" >&2
    exit 1
  fi
}

# Sets `cc`, `c_flags` and `c_link_flags` for a tool that calls the C compiler
# itself. As in Cabal, the code sees the macros that Haskell code sees, and the
# headers of all packages.
set_c_flags() {
  local flag index databases=(--global) include_dirs directory
  cc="$(ghc --info | sed -n 's/.*"C compiler command","\([^"]*\)".*/\1/p')"

  : > ../Macros.hs
  ghc "${package_flags[@]}" -cpp -E -optP-dM ../Macros.hs -o ../Macros.hspp
  # The C compiler itself defines the others.
  grep -E '^#define (__GLASGOW_HASKELL|(MIN_)?VERSION_|[a-z0-9_]+_(HOST|BUILD)_(OS|ARCH) )' ../Macros.hspp > ../macros.h
  c_flags=(-include "$(cd .. && pwd)/macros.h" "${cpp_flags[@]#-optP}")

  for flag in "${common_flags[@]}" "${foreign_flags[@]}"; do
    case "$flag" in
      -I*) c_flags+=("$flag") ;;
      -optcxx*) ;;
      -optc*) c_flags+=("${flag#-optc}") ;;
    esac
  done
  for index in "${!package_flags[@]}"; do
    if [ "${package_flags[index]}" = -package-db ]; then
      databases+=("--package-db=${package_flags[index + 1]}")
    fi
  done
  while read -ra include_dirs; do
    for directory in "${include_dirs[@]}"; do
      c_flags+=("-I$directory")
    done
  done < <(ghc-pkg field '*' include-dirs --simple-output "${databases[@]}")

  c_link_flags=()
  for flag in "${link_flags[@]}"; do
    case "$flag" in
      -L* | -l*) c_link_flags+=("$flag") ;;
      -optl*) c_link_flags+=("${flag#-optl}") ;;
    esac
  done
}
