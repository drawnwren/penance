# Small helpers of the builders: names, shell text and wrappers.
scope:
let
  inherit (scope)
    lib
    pkgs
    ;
in
rec {
  # Every Haskell output, so that dependents stop at unchanged inputs.
  contentAddressedAttrs = {
    __contentAddressed = true;
    outputHashMode = "recursive";
    outputHashAlgo = "sha256";
  };

  # `A.B.C` as the path `A/B/C`.
  moduleBase = lib.replaceStrings [ "." ] [ "/" ];

  sanitizeName = value: lib.replaceStrings [ ":" "/" " " ] [ "-" "-" "-" ] value;

  shellArrayLines =
    values:
    lib.concatMapStringsSep "\n" (value: "              ${lib.escapeShellArg (toString value)}") values;

  # A foreign library contains the Haskell code it uses if it is `standalone`, and
  # else loads the shared Haskell libraries, as Cabal does.
  linksDynamically =
    component: component.kind == "foreign-library" && !component.foreignLibrary.standalone;

  # The file, its `soname`, and the name that `-l` finds, as Cabal has them.
  foreignLibraryNames =
    component:
    let
      name = "lib${lib.removePrefix "flib:" component.name}";
      inherit (component.foreignLibrary) version;
      versioned =
        numbers:
        if pkgs.stdenv.hostPlatform.isDarwin then
          "${lib.concatStringsSep "." ([ name ] ++ numbers)}.dylib"
        else
          lib.concatStringsSep "." (
            [
              name
              "so"
            ]
            ++ numbers
          );
    in
    {
      file = versioned version;
      soname = versioned (lib.take 1 version);
      link = versioned [ ];
    };

  # The program of `exe:NAME`, `test:NAME` or `bench:NAME`.
  componentBinName = component: lib.last (lib.splitString ":" component.name);

  # GHC flags for the package databases of these outputs.
  packageDbFlags = lib.concatMap (output: [
    "-package-db"
    "${output}/lib/package.conf.d"
  ]);

  # Runs `command`, and explains a splice that could not load a library.
  explainSplices =
    component: command:
    if !component.needsFullDb || component.spliceDepends == null then
      command
    else
      ''
        ${command} 2>&1 | tee ../compile.log || {
          if grep -qE "undefined symbol|unknown symbol|find the following symbol|could not be loaded|load(ing)? .*\.(so|dylib|a)|dynamic library" ../compile.log; then
            echo ${lib.escapeShellArg "penanceProject: if a splice in ${component.name} runs code of a local package other than [${lib.concatStringsSep " " component.spliceDepends}], name every such package in `x-splice-depends`"} >&2
          fi
          exit 1
        }'';

  # Shell that seeds `../build` from an earlier build of the same component, and
  # the derivation attributes it needs. Both are empty when that is not possible.
  seedObjectsFor =
    {
      # The component, from `component.nix`.
      context,
      previous,
      flagValues,
      modules,
    }:
    let
      inherit (context)
        component
        dependencyOptions
        externalContext
        hpkgs
        ;
      earlier = previous.seed or null;
      # GHC does not record what these ran; see seed-objects.sh.
      unrecorded =
        option: option == "-F" || lib.hasPrefix "-pgm" option || lib.hasPrefix "-fplugin" option;
      usable =
        earlier != null
        && earlier.unitId == component.unitId
        && earlier.ghc == hpkgs.ghc
        && component.holes == [ ]
        && !(builtins.any unrecorded (component.ghcOptions ++ context.ghcOptions));
      inputs = [
        hpkgs.ghc
      ]
      ++ map (unitId: externalContext.slices.${unitId}) flagValues.closureHackageUnitIds
      ++ flagValues.localDbs
      ++ lib.concatMap (input: [
        (lib.getDev input)
        (lib.getLib input)
      ]) (dependencyOptions.buildInputs ++ dependencyOptions.nativeBuildInputs);

    in
    if usable then
      {
        attrs.seedInputs = lib.concatMapStringsSep "\n" toString inputs;
        script = "bash ${./tools/seed-objects.sh} ${earlier.objects} ${earlier.source} ../build ${builtins.storeDir} ${
          if modules == null then
            "../modules"
          else
            pkgs.writeText "penance-modules" (lib.concatMapStrings (module: "${moduleBase module}\n") modules)
        }\n";
      }
    else
      {
        attrs = { };
        script = "";
      };

  # Arguments for `wrapProgram`.
  runtimeWrapperArgsFor =
    { runtimeInputs, runtimeEnvironment, ... }:
    lib.optionals (runtimeInputs != [ ]) [
      "--prefix"
      "PATH"
      ":"
      (lib.makeBinPath runtimeInputs)
    ]
    ++ lib.concatMap (name: [
      "--set-default"
      name
      (toString runtimeEnvironment.${name})
    ]) (builtins.attrNames runtimeEnvironment);
}
