# `repent` writes an `hie.yaml` with which HLS checks a project without Cabal.
{
  lib,
  pkgs,
  penanceLib,
  repent,
}:
let
  # Runs `script` in a copy of the project, with the tools of its shell.
  check =
    name: src: script:
    let
      project = penanceLib.penanceProject {
        inherit src;
        hackageNix = src + "/nix/penance-hackage";
      };
      shell = project.devShells.default;
    in
    pkgs.runCommand "penance-hie-${name}"
      {
        nativeBuildInputs = [
          # First, to check that it does not bring a GHC that shadows the project's.
          project.tools.haskell-language-server
          shell.penanceGhc
          pkgs.cabal-install
          repent
        ];
        inherit (shell) PENANCE_COMPILER PENANCE_GHC_PKG PENANCE_INDEX_STATE;
      }
      ''
        cp -R ${src} project
        chmod -R u+w project
        cd project
        export HOME="$TMPDIR/home"
        mkdir -p "$HOME"

        # Checks every module from a directory that is not the project's, since
        # an editor may start HLS anywhere, and with no Cabal to fall back on.
        typecheck() {
          mkdir -p "$TMPDIR/bin"
          printf '#!${pkgs.runtimeShell}\necho "HLS ran Cabal" >&2\nexit 1\n' > "$TMPDIR/bin/cabal"
          chmod +x "$TMPDIR/bin/cabal"
          find "$PWD" -name '*.hs' -not -path '*/dist-penance/*' | sort > "$TMPDIR/sources"
          (cd / && PATH="$TMPDIR/bin:$PATH" timeout 300 haskell-language-server typecheck $(cat "$TMPDIR/sources")) > hls.log 2>&1 || {
            cat hls.log >&2
            return 1
          }
          # HLS counts a file with type errors as one that worked.
          if grep -A 3 DiagnosticSeverity_Error hls.log >&2; then return 1; fi
          grep "($(wc -l < "$TMPDIR/sources") files\? worked, 0 files failed)" hls.log
        }
        ${script}
        touch "$out"
      '';
  fixture = name: ../../tests/fixtures + "/${name}";
in
pkgs.linkFarm "penance-hie" {
  # Splices that run local libraries.
  splices = check "splices" (fixture "splice-depends") ''
    repent
    typecheck
  '';

  # Hackage packages, sublibraries, and programs.
  dependencies = check "dependencies" (fixture "module-dependencies") ''
    # HLS has to ask Cabal about the program with `mixins`.
    repent 2> mixins.log
    grep -q 'app:exe:app-c.*mixins' mixins.log
    test ! -e hie.yaml
    sed -i '/^-- C code/,$d' app/app.cabal
    rm -r app/exe/MainC.hs edits */edits 2> /dev/null || true
    repent
    typecheck

    # A type error in a library shows up without building anything.
    printf '\nbroken :: Int\nbroken = "no"\n' >> render/src/Render.hs
    if typecheck 2> /dev/null; then
      echo "HLS missed a type error" >&2
      exit 1
    fi
    grep -A 9 'render/src/Render.hs' hls.log | grep -q DiagnosticSeverity_Error
  '';

  # 120 modules, with splices that run Hackage packages.
  workflows = check "workflows" ../../tests/bench/workflows/project ''
    repent
    typecheck
  '';

  files = check "files" (fixture "simple-lib") ''
    # A module that Cabal writes.
    sed -i "s/^\( *\)exposed-modules:.*/&\n\1other-modules: Paths_simple_lib, UsesPaths/" simple-lib.cabal
    printf 'module UsesPaths where\nimport Paths_simple_lib (version)\nused = version\n' > src/UsesPaths.hs
    repent
    typecheck

    # Running it again replaces its own files.
    cp hie.yaml first.yaml
    repent
    cmp first.yaml hie.yaml

    echo 'cradle: {}' > hie.yaml
    repent 2> kept.log
    grep -q 'kept hie.yaml' kept.log
    test "$(cat hie.yaml)" = 'cradle: {}'

    rm -r hie.yaml dist-penance
    repent --no-hie
    repent --out elsewhere.lock
    repent --check penance.lock
    test ! -e hie.yaml
    test ! -e dist-penance

    # What it cannot describe is left to Cabal, without a stale file in the way.
    repent
    printf 'x\n' > src/Made.x
    sed -i 's/UsesPaths/&, Made/' simple-lib.cabal
    repent 2> left.log
    grep -q 'preprocessor' left.log
    test ! -e hie.yaml
  '';
}
