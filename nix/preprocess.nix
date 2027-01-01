# Directories to search for the modules that a preprocessor or Cabal makes. Each
# comes from its own derivation, but c2hs modules can depend on each other.
{
  lib,
  pkgs,
  contentAddressedAttrs,
  matchesFilePattern,
  modulePath,
  packageRoot,
  sanitizeName,
  ...
}:

# The component, from `component.nix`.
{
  name,
  hpkgs,
  srcPath,
  pkg,
  component,
  externalContext,
  dependencyOptions,
  setup,
  otherFiles,
  ...
}@context:
let
  root = packageRoot srcPath pkg;
  label = "${pkg.name}:${component.name}";
  inherit (component) generated;
  isC2hs = item: lib.hasSuffix ".chs" (item.source or "");
  c2hsModules = builtins.filter isC2hs generated;

  lockedTool =
    tool:
    let
      units = builtins.filter (
        unitId: externalContext.unitsById.${unitId}.name == tool
      ) component.externalExeDepends;
    in
    if units == [ ] then
      throw "penanceProject: `${label}` has a module made by `${tool}`; add `build-tool-depends: ${tool}:${tool}` and run `repent`"
    else
      "${externalContext.packages.${builtins.head units}}/bin/${tool}";

  # Runs a preprocessor next to the package's other files.
  preprocessor =
    derivationName: script:
    pkgs.runCommand derivationName (
      {
        nativeBuildInputs = [ hpkgs.ghc ] ++ context.nativeBuildInputs;
        inherit (dependencyOptions) buildInputs;
      }
      // contentAddressedAttrs
    ) script;
  # Brings a source to the place it has in the package.
  installSource = source: ''
    install -D -m 644 ${
      builtins.path {
        path = root + "/${source}";
        name = baseNameOf source;
      }
    } ${lib.escapeShellArg source}
  '';
  # For preprocessors that read C headers. Sets `cc`, `c_flags` and `c_link_flags`.
  enterWithCFlags = ''
    ${context.enterSource otherFiles}
    ${context.setFlags (context.flagValues { localDbAttr = "dbIface"; })}
    ${context.setForeignFlags}
    ${context.setLinkFlags}
    set_c_flags
  '';

  # The modules Cabal writes: `Paths_` and `PackageInfo_`.
  writeModule =
    {
      module,
      text,
      dataDir ? null,
      dataFiles ? [ ],
    }:
    let
      dataRoot = if dataDir == "" then root else root + "/${dataDir}";
      data =
        if dataFiles == [ ] then
          pkgs.emptyDirectory
        else
          builtins.path {
            path = dataRoot;
            name = "penance-${sanitizeName pkg.name}-data";
            filter =
              path: type:
              let
                rel = lib.removePrefix "${toString dataRoot}/" (toString path);
              in
              builtins.any (pattern: matchesFilePattern pattern rel type) dataFiles;
          };
    in
    pkgs.writeTextDir (modulePath module) (
      if dataDir == null then text else lib.replaceStrings [ "@PENANCE_DATA_DIR@" ] [ "${data}" ] text
    );

  c2hsSources = preprocessor "penance-${name}-c2hs-source" ''
    ${enterWithCFlags}
    ${lib.concatMapStrings (item: ''
      ${installSource item.source}
      mkdir -p "$out/$(dirname ${lib.escapeShellArg (modulePath item.module)})"
    '') c2hsModules}
    convert() {
      ${lockedTool "c2hs"} --cpp="$cc" --cppopts=-E "''${c_flags[@]/#/--cppopts=}" \
        --include="$out" --output-dir="$out" --output="$2" "$1"
    }
    # A module needs the .chi files of those it imports, so repeat until
    # all are done or none of the rest works.
    pending=(${
      lib.escapeShellArgs (map (item: "${item.source}:${modulePath item.module}") c2hsModules)
    })
    while [ "''${#pending[@]}" -gt 0 ]; do
      failed=()
      for item in "''${pending[@]}"; do
        convert "''${item%%:*}" "''${item#*:}" > "$TMPDIR/log" 2>&1 || {
          failed+=("$item")
          cp "$TMPDIR/log" "$TMPDIR/failure"
        }
      done
      if [ "''${#failed[@]}" = "''${#pending[@]}" ]; then
        cat "$TMPDIR/failure" >&2
        exit 1
      fi
      pending=("''${failed[@]}")
    done
    # Its header is only for C code; GHC finds the functions by linking.
    find "$out" -name '*.chs.h' -delete
  '';

  preprocess =
    { module, source }:
    let
      output = ''"$out"/${lib.escapeShellArg (modulePath module)}'';
      input = lib.escapeShellArg source;
      steps =
        if lib.hasSuffix ".x" source then
          {
            enter = "";
            run = "${lockedTool "alex"} -g -o ${output} ${input}";
          }
        else if lib.hasSuffix ".y" source || lib.hasSuffix ".ly" source then
          {
            enter = "";
            run = "${lockedTool "happy"} -agc -o ${output} ${input}";
          }
        else if lib.hasSuffix ".hsc" source then
          {
            enter = enterWithCFlags;
            run = ''
              hsc2hs --cc="$cc" --ld="$cc" "''${c_flags[@]/#/--cflag=}" "''${c_link_flags[@]/#/--lflag=}" \
                ${lib.escapeShellArgs (component.hsc2hsOptions or [ ])} -o ${output} ${input}'';
          }
        else
          throw "penanceProject: `${label}` has the module `${module}` made from `${source}`, which Penance cannot preprocess";
    in
    preprocessor "penance-${sanitizeName pkg.name}-${module}-source" ''
      ${steps.enter}
      ${installSource source}
      mkdir -p "$(dirname ${output})"
      ${steps.run}
    '';
in
map (item: if item ? text then writeModule item else preprocess item) (
  builtins.filter (item: !isC2hs item) generated
)
++ lib.optional (c2hsModules != [ ]) c2hsSources
++ lib.optional (setup != null) "${setup}/modules/${sanitizeName component.name}"
