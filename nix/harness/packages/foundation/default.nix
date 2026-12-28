{
  ghcWasm,
  haskellNix,
  hackageStateVarVersion,
  pkgsFor,
  stackageResolver,
  system,
  ...
}:
let
  pkgs = pkgsFor.${system};
  haskellNixPkgs = import haskellNix.inputs.nixpkgs-unstable {
    inherit system;
    overlays = [ haskellNix.overlay ];
    inherit (haskellNix) config;
  };
  repentCabalIndexState = "2026-05-22T01:04:11Z";
  repentHackageIndex = pkgs.fetchurl {
    name = "penance-hackage-index-${
      builtins.replaceStrings [ ":" ] [ "" ] repentCabalIndexState
    }.tar.gz";
    url = "https://hackage.haskell.org/01-index.tar.gz";
    hash = "sha256-2w7hxEBCz+3e89B0ix6fc/RkZI50FfT7LSU8wbn3qrA=";
    downloadToTemp = true;
    nativeBuildInputs = [ pkgs.python3 ];
    postFetch = ''
      python - "$downloadedFile" "$out" <<'PY'
      import datetime
      import gzip
      import sys

      source_path, output_path = sys.argv[1:]
      cutoff = int(
          datetime.datetime.fromisoformat("${repentCabalIndexState}".replace("Z", "+00:00")).timestamp()
      )

      with gzip.open(source_path, "rb") as source:
          with open(output_path, "wb") as raw_output:
              with gzip.GzipFile(
                  fileobj=raw_output,
                  mode="wb",
                  filename="",
                  mtime=0,
                  compresslevel=6,
              ) as output:
                  while True:
                      header = source.read(512)
                      if not header or header == bytes(512):
                          output.write(bytes(1024))
                          break
                      if len(header) != 512:
                          raise RuntimeError("truncated Hackage tar header")
                      size = int(header[124:136].rstrip(b"\x00 ") or b"0", 8)
                      mtime = int(header[136:148].rstrip(b"\x00 ") or b"0", 8)
                      contents = source.read(((size + 511) // 512) * 512)
                      if mtime <= cutoff:
                          output.write(header)
                          output.write(contents)

      with open(output_path, "r+b") as output:
          output.seek(9)
          output.write(bytes([0xff]))
      PY
    '';
  };
  repentHackageRepo =
    pkgs.runCommand
      "penance-hackage-repo-${builtins.replaceStrings [ ":" ] [ "" ] repentCabalIndexState}"
      { }
      ''
        mkdir -p "$out"
        ln -s ${repentHackageIndex} "$out/01-index.tar.gz"

        expires=4000-01-01T00:00:00Z
        cat > "$out/root.json" <<EOF
        {"signatures":[],"signed":{"_type":"Root","expires":"$expires","keys":{},"roles":{"mirrors":{"keyids":[],"threshold":0},"root":{"keyids":[],"threshold":0},"snapshot":{"keyids":[],"threshold":0},"targets":{"keyids":[],"threshold":0},"timestamp":{"keyids":[],"threshold":0}},"version":1}}
        EOF
        cat > "$out/mirrors.json" <<EOF
        {"signatures":[],"signed":{"_type":"Mirrorlist","expires":"$expires","mirrors":[],"version":1}}
        EOF

        file_metadata() {
          local path="$1"
          printf '"hashes":{"md5":"%s","sha256":"%s"},"length":%s' \
            "$(md5sum "$path" | cut -d ' ' -f 1)" \
            "$(sha256sum "$path" | cut -d ' ' -f 1)" \
            "$(stat --dereference --printf='%s' "$path")"
        }

        cat > "$out/snapshot.json" <<EOF
        {"signatures":[],"signed":{"_type":"Snapshot","expires":"$expires","meta":{"<repo>/01-index.tar.gz":{$(file_metadata "$out/01-index.tar.gz")},"<repo>/root.json":{$(file_metadata "$out/root.json")},"<repo>/mirrors.json":{$(file_metadata "$out/mirrors.json")}},"version":1}}
        EOF
        cat > "$out/timestamp.json" <<EOF
        {"signatures":[],"signed":{"_type":"Timestamp","expires":"$expires","meta":{"<repo>/snapshot.json":{$(file_metadata "$out/snapshot.json")}},"version":1}}
        EOF
      '';
  repentCabalDir =
    pkgs.runCommand
      "penance-cabal-index-${builtins.replaceStrings [ ":" ] [ "" ] repentCabalIndexState}"
      {
        nativeBuildInputs = [ pkgs.cabal-install ];
      }
      ''
        export HOME="$TMPDIR/home"
        export CABAL_DIR="$TMPDIR/cabal"
        mkdir -p "$HOME" "$CABAL_DIR/packages/hackage.haskell.org"

        cat > "$CABAL_DIR/config" <<EOF
        repository hackage.haskell.org
          url: file:${repentHackageRepo}
          secure: True
          root-keys: aaa
          key-threshold: 0
        EOF
        cabal update hackage.haskell.org

        mkdir -p "$out"
        cp -R "$CABAL_DIR/packages" "$out/packages"
        cat > "$out/config" <<'EOF'
        repository hackage.haskell.org
          url: https://hackage.haskell.org/
          secure: True
        EOF
      '';
  hpkgs = pkgs.haskell.packages.ghc9123 or pkgs.haskellPackages;
  # Builds Penance's own tools from the same source as the GHC-Wasm 9.10 planner.
  # Projects are never compiled with it.
  toolHpkgs = pkgs.haskell.packages.ghc9102;
  benchHpkgs = pkgs.haskell.packages.ghc9123 or hpkgs;
  benchGhc = pkgs.haskell.compiler.ghc9123 or benchHpkgs.ghc;
  stripBin = "${pkgs.stdenv.cc.bintools.bintools}/bin/strip";
  writeMetadataJson = metadata: ''
    cat > "$out/metadata.json" <<'JSON'
    ${builtins.toJSON metadata}
    JSON
  '';
  assertCrossHelloElf = ''
    file "$out/bin/cross-hello" > "$out/file.txt"
    grep -E 'ELF.*(aarch64|ARM aarch64)' "$out/file.txt"
  '';
  haskellNixCrossAarch64 = haskellNixPkgs.pkgsCross.aarch64-multiplatform;
  backpackSrc = ../../../../tests/fixtures/backpack-multi-instance;
  cSourcesSrc = ../../../../tests/fixtures/c-sources;
  crossHelloSrc = ../../../../tests/fixtures/cross-hello;
  hsBootThSrc = ../../../../tests/fixtures/hs-boot-th;
  lockExternalSrc = ../../../../tests/fixtures/lock-external;
  localThDependencySrc = ../../../../tests/fixtures/local-th-dependency;
  moduleCutoff30Src = ../../../../tests/fixtures/module-cutoff-30;
  multiInstanceExternalSrc = ../../../../tests/fixtures/multi-instance-external;
  simpleLibSrc = ../../../../tests/fixtures/simple-lib;
  benchSrc = ../../../../tests/bench/vs-haskell-nix/project;
  benchLock = builtins.fromJSON (builtins.readFile (benchSrc + "/penance.lock"));
  benchGhcPackageNames = map (unit: unit.name) (
    builtins.filter (unit: unit.source == "ghc-boot" && unit.name != "base") benchLock.externalUnits
  );
  benchGhcPackageFlags = pkgs.lib.concatMapStringsSep " " (
    name: "-package ${name}"
  ) benchGhcPackageNames;
  crossHaskellCompilerName = "ghc9123";
  crossHaskellCompilerAttr = haskellNixPkgs.haskell-nix.resolve-compiler-name crossHaskellCompilerName;
  crossHaskellTarget = "aarch64-unknown-linux-gnu";
  # The same Rts.hs fix must land in the hadrian input drv and in the
  # in-tree hadrian sources that GHC's build uses.
  patchHadrianRtsRules = dir: ''
    substituteInPlace ${dir}/Rules/Rts.hs \
      --replace-fail 'when osxHost $ cmd' 'when (osxHost && libSuf == ".dylib") $ cmd'
  '';
  crossHaskellHadrianFor =
    ghc:
    ghc.hadrian.overrideAttrs (old: {
      postPatch = (old.postPatch or "") + patchHadrianRtsRules "src";
    });
  crossHaskellGhcFor =
    ghc:
    (ghc.override {
      useLLVM = true;
      libffi = null;
      ghcFlavour = "quickest+llvm";
      hadrian = crossHaskellHadrianFor ghc;
      enableProfiledLibs = false;
      enableDocs = false;
    }).overrideAttrs
      (old: {
        postPatch = (old.postPatch or "") + patchHadrianRtsRules "hadrian/src";
        # nixpkgs sets a UTF-8 locale only when docs are built, but hadrian needs one
        # to read non-ASCII file names in the GHC sources.
        preConfigure = ''
          export LANG=C.UTF-8
        ''
        + (old.preConfigure or "");
        hadrianFlags = (old.hadrianFlags or [ ]) ++ [
          "*.*.ghc.*.opts += -I${haskellNixCrossAarch64.libffi.dev}/include"
        ];
      });
  haskellNixCompilerShapeFor =
    baseCompiler: ghc:
    haskellNixPkgs.haskell-nix.haskellLib.makeCompilerDeps (
      ghc.overrideAttrs (old: {
        passthru = (old.passthru or { }) // {
          raw-src = baseCompiler.raw-src or baseCompiler.buildGHC.raw-src;
          buildGHC = benchHpkgs.ghc;
          targetPrefix = ghc.targetPrefix or "${crossHaskellTarget}-";
          version = ghc.version or baseCompiler.version;
        };
      })
    );
  stackageStateVarSnapshot =
    ../../../../tests/fixtures/stackage + "/${stackageResolver}-StateVar.yaml";
  # From https://raw.githubusercontent.com/commercialhaskell/stackage-snapshots/master/nightly/2026/3/27.yaml
  stackageStateVarSnapshotHash = "ba4dd7c5e8f49cdb72350c494be9a4c39b585f731b5e05b1e332c87e95874e02";
  stackageStateVarSnapshotLine =
    pkgs.lib.findFirst (line: pkgs.lib.hasPrefix "- hackage: StateVar-" line)
      (throw "StateVar is missing from ${stackageResolver} snapshot")
      (pkgs.lib.splitString "\n" (builtins.readFile stackageStateVarSnapshot));
  stackageStateVarVersion = builtins.head (
    pkgs.lib.splitString "@" (pkgs.lib.removePrefix "- hackage: StateVar-" stackageStateVarSnapshotLine)
  );
in
{
  inherit
    ghcWasm
    haskellNix
    hackageStateVarVersion
    stackageResolver
    system
    pkgs
    haskellNixPkgs
    repentCabalIndexState
    repentHackageIndex
    repentHackageRepo
    repentCabalDir
    hpkgs
    toolHpkgs
    benchHpkgs
    benchGhc
    stripBin
    writeMetadataJson
    assertCrossHelloElf
    haskellNixCrossAarch64
    backpackSrc
    cSourcesSrc
    crossHelloSrc
    hsBootThSrc
    lockExternalSrc
    localThDependencySrc
    moduleCutoff30Src
    multiInstanceExternalSrc
    simpleLibSrc
    benchSrc
    benchLock
    benchGhcPackageNames
    benchGhcPackageFlags
    crossHaskellCompilerName
    crossHaskellCompilerAttr
    crossHaskellTarget
    patchHadrianRtsRules
    crossHaskellHadrianFor
    crossHaskellGhcFor
    haskellNixCompilerShapeFor
    stackageStateVarSnapshot
    stackageStateVarSnapshotHash
    stackageStateVarSnapshotLine
    stackageStateVarVersion
    ;
}
