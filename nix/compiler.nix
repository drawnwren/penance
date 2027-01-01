# The compiler that a lock names, and the tools that go with it.
scope:
let
  inherit (scope)
    lib
    pkgs
    ;
in
rec {
  compilerAttrFor =
    compiler:
    let
      version = lib.removePrefix "ghc-" compiler;
      packageAttr = "ghc${lib.replaceStrings [ "." ] [ "" ] version}";
    in
    if !lib.hasPrefix "ghc-" compiler || version == "" then
      throw "penanceProject: malformed compiler identifier `${compiler}`"
    else if lib.versionOlder version "9.12" then
      # The first release with `-fobject-determinism`.
      throw
        "penanceProject: `${compiler}` is too old; Penance needs GHC 9.12 or newer. Change `compiler`, then run `repent`"
    else if !(builtins.elem (lib.versions.majorMinor version) canonicalSeries) then
      throw "penanceProject: `${compiler}` is not supported; Penance can canonicalize the interfaces of GHC ${lib.concatStringsSep " and " canonicalSeries}"
    else
      packageAttr;

  # The canonicalizer uses the GHC API, which changes between series.
  canonicalSeries = [
    "9.12"
    "9.14"
  ];

  compilerPackagesFor =
    compiler:
    let
      packageAttr = compilerAttrFor compiler;
    in
    if builtins.hasAttr packageAttr pkgs.haskell.packages then
      builtins.getAttr packageAttr pkgs.haskell.packages
    else
      throw "penanceProject: compiler `${compiler}` is unavailable as pkgs.haskell.packages.${packageAttr}";

  compilerToolNames = [
    "cabal-fmt"
    "cabal-install"
    "fourmolu"
    "ghcid"
    "haskell-language-server"
    "hlint"
    "hoogle"
    "ormolu"
  ];

  # Nixpkgs' HLS propagates a bare GHC. In a shell it would come before the
  # project's GHC on PATH, and hide the Hackage packages from HLS and the user.
  withoutPropagatedGhc =
    tool:
    pkgs.runCommand tool.name
      {
        inherit (tool) pname version meta;
        passthru.unwrapped = tool;
      }
      ''
        mkdir "$out"
        ln -s ${tool}/bin "$out/bin"
      '';

  compilerToolsFor =
    compiler:
    let
      compilerPackages = compilerPackagesFor compiler;
    in
    lib.genAttrs compilerToolNames (
      name:
      if builtins.hasAttr name compilerPackages then
        (if name == "haskell-language-server" then withoutPropagatedGhc else lib.id) (
          builtins.getAttr name compilerPackages
        )
      else
        throw "penanceProject: compiler `${compiler}` does not provide developer tool `${name}`"
    );

  # `-fobject-determinism` keeps parallel output identical at any core count.
  # Without it, symbol names depend on how the modules were scheduled.
  # All of GHC's threads stop to collect garbage; more memory makes that rarer.
  parallelMakeFlags = ''-fobject-determinism -j"$NIX_BUILD_CORES" +RTS -A32m -n4m -RTS'';

  # For a component without dynamic objects. Splices run its own modules from
  # bytecode, which is much quicker than compiling twice. Its interfaces keep
  # their Core, so that a later build can make bytecode of modules it reuses;
  # `penance-iface-canon` removes that from what dependents see.
  bytecodeSpliceFlags =
    component:
    lib.optionals component.needsFullDb [
      "-fprefer-byte-code"
      "-fwrite-if-simplified-core"
    ];

  # mold takes two thirds of the time of gold, which GHC picks. Its wrapper is for
  # programs that run on this platform, so a cross compiler keeps its own linker.
  linkersFor =
    ghc: lib.optional (pkgs.stdenv.hostPlatform.isLinux && ghc.targetPrefix or null == "") pkgs.mold;

  # These come first: the last `-fuse-ld` counts, so a project can choose another.
  linkerFlags =
    ghc:
    lib.concatMap (linker: [
      "-optl-fuse-ld=mold"
      "-optl-B${linker}/bin"
    ]) (linkersFor ghc);

  # Ids under which GHC's own libraries are installed, in one file for each name.
  # They depend on the compiler, so the lock does not have them.
  bootUnitIdsFor =
    ghc:
    pkgs.runCommand "penance-boot-unit-ids" { nativeBuildInputs = [ ghc ]; } ''
      mkdir "$out"
      ghc-pkg --global field '*' name,id --simple-output | while read -r name && read -r id; do
        printf '%s\n' "$id" >> "$out/$name"
      done
    '';

  # GHC reads only interfaces of its own version, so the compiler that writes them
  # also compiles this. As above, it runs on the building machine.
  ifaceCanonicalizerFor =
    compiler:
    pkgs.runCommand "penance-iface-canon"
      { nativeBuildInputs = [ (compilerPackagesFor compiler).ghc ]; }
      ''
        mkdir -p "$out/bin" build
        ghc -O1 -outputdir build -package ghc -package directory \
          ${../planner-bin/src/IfaceCanonMain.hs} -o "$out/bin/penance-iface-canon"
      '';
}
