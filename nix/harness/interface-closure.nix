# The interfaces of a library must not refer to its modules' sources. Dependents
# would be compiled again after every edit to one of them.
{
  lib,
  pkgs,
  penanceLib,
}:
let
  fixtures = ../../tests/fixtures;
  interfacesOf =
    name: arguments:
    let
      project = penanceLib.penanceProject ({ src = fixtures + "/${name}"; } // arguments);
    in
    lib.concatMap (package: lib.optional (package.components ? lib) package.components.lib.dbIface) (
      builtins.attrValues project.packages
    );
  closure = pkgs.closureInfo {
    rootPaths =
      interfacesOf "c-sources" { }
      ++ interfacesOf "foreign-code" { buildInputs = [ pkgs.zlib ]; }
      ++ interfacesOf "local-th-dependency" { };
  };
in
pkgs.runCommand "penance-interface-closure" { } ''
  grep -e '-penance-.*-source$' ${closure}/store-paths > sources
  while IFS= read -r source; do
    find "$source" -name '*.hs'
  done < sources > modules
  if [ -s modules ]; then
    echo "these sources would cause rebuilds:" >&2
    cat modules >&2
    exit 1
  fi
  touch "$out"
''
