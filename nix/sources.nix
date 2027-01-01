# Which files of a package a component can see.
scope:
let
  inherit (scope)
    lib
    moduleBase
    sanitizeName
    ;
in
rec {
  modulePath =
    moduleName:
    if lib.hasSuffix ".hs" moduleName || lib.hasSuffix ".lhs" moduleName then
      moduleName
    else
      "${moduleBase moduleName}.hs";

  normalizeSourceDir =
    dir:
    let
      noPrefix = lib.removePrefix "./" dir;
      noSuffix = lib.removeSuffix "/" noPrefix;
    in
    if noSuffix == "" then "." else noSuffix;

  componentForeignSourceFiles =
    component: component.foreignSources ++ component.includes ++ component.installIncludes;

  componentForeignSourceDirs = component: component.includeDirs ++ component.extraLibDirs;

  # Whether `extra-source-files` or `data-files` pattern `pattern` names the file
  # or directory `rel`, or something below that directory.
  matchesFilePattern =
    pattern: rel: type:
    let
      wildcard = lib.replaceStrings [ "\\*\\*/" "\\*" ] [ "(.*/)?" "[^/]*" ] (lib.escapeRegex pattern);
      parts = lib.splitString "/" pattern;
      firstWildcard = lib.lists.findFirstIndex (lib.hasInfix "*") (lib.length parts - 1) parts;
      static = lib.concatStringsSep "/" (lib.take firstWildcard parts);
    in
    if type == "directory" then
      lib.hasPrefix "${rel}/" "${static}/"
      || (lib.hasInfix "**" pattern && (static == "" || lib.hasPrefix "${static}/" rel))
    else
      builtins.match wildcard rel != null;

  haskellSuffixes = [
    ".hs"
    ".lhs"
    ".hsig"
    ".hs-boot"
    ".lhs-boot"
    ".x"
    ".y"
    ".ly"
    ".hsc"
    ".chs"
  ];

  packageRoot = srcPath: pkg: if pkg.path == "." then srcPath else srcPath + "/${pkg.path}";

  # The files of a package that some of its components can see.
  packageFiles =
    {
      srcPath,
      pkg,
      name,
      components,
      # With `false`, only the files that are not modules.
      modules ? true,
    }:
    let
      root = packageRoot srcPath pkg;
      rootString = toString root;
      union = field: lib.unique (lib.concatMap field components);
      directories = map normalizeSourceDir (
        union (component: component.sourceDirs ++ componentForeignSourceDirs component)
      );
      files = map normalizeSourceDir (union componentForeignSourceFiles);
      patterns = union (component: component.extraFiles);
      belongsToDirectory =
        rel: dir: dir == "." || rel == dir || lib.hasPrefix "${dir}/" rel || lib.hasPrefix "${rel}/" dir;
      belongsToFile = rel: file: rel == file || lib.hasPrefix "${rel}/" file;
      isModule = rel: builtins.any (suffix: lib.hasSuffix suffix rel) haskellSuffixes;
    in
    builtins.path {
      path = root;
      name = "penance-${sanitizeName pkg.name}-${sanitizeName name}-source";
      filter =
        path: type:
        let
          rel = lib.removePrefix "${rootString}/" (toString path);
        in
        toString path == rootString
        || builtins.any (pattern: matchesFilePattern pattern rel type) patterns
        ||
          (modules || type == "directory" || !(isModule rel))
          && (builtins.any (belongsToDirectory rel) directories || builtins.any (belongsToFile rel) files);
    };
}
