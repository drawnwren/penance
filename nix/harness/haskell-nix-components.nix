# The components of a haskell.nix package, under the names that Penance gives them.
{ lib }:
package:
let
  present = lib.filterAttrs (_: derivation: derivation != null);
  named =
    prefix: kind: group:
    lib.mapAttrsToList (name: derivation: {
      inherit kind derivation;
      component = "${prefix}:${name}";
    }) (present (package.components.${group} or { }));
in
lib.optional (package.components.library or null != null) {
  kind = "library";
  derivation = package.components.library;
  component = "lib";
}
++ named "lib" "library" "sublibs"
++ named "exe" "executable" "exes"
++ named "test" "test-suite" "tests"
++ named "bench" "benchmark" "benchmarks"
