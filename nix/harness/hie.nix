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

        # HLS names packages by version, which has to mean one of them.
        ghc-pkg list --global --simple-output | tr " " "\n" | sort | uniq -d > "$TMPDIR/twice"
        if [ -s "$TMPDIR/twice" ]; then
          echo "the shell has several builds of: $(tr "\n" " " < "$TMPDIR/twice")" >&2
          exit 1
        fi

        ${import ./hls-typecheck.nix}
        # Checks every module from a directory that is not the project's, since
        # an editor may start HLS anywhere, and with no Cabal to fall back on.
        typecheck() {
          mkdir -p "$TMPDIR/bin"
          printf '#!${pkgs.runtimeShell}\necho "HLS ran Cabal" >&2\nexit 1\n' > "$TMPDIR/bin/cabal"
          chmod +x "$TMPDIR/bin/cabal"
          local sources
          sources="$(find "$PWD" -name '*.hs' -not -path '*/dist-penance/*' | sort)"
          (cd / && PATH="$TMPDIR/bin:$PATH" && hls_typecheck $sources)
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
    grep -A 9 'render/src/Render.hs' "$TMPDIR/hls.log" | grep -q DiagnosticSeverity_Error
  '';

  # 120 modules, with splices that run Hackage packages.
  workflows = check "workflows" ../../tests/bench/workflows/project ''
    # A sublibrary of `attoparsec` has the same name and version to GHC, which picks
    # either. Only ids tell them apart.
    sed -i 's/^    aeson,/&\n    attoparsec,/; s/^  exposed-modules:/&\n    Workflow.Core.Parser/' core/workflow-core.cabal
    printf 'module Workflow.Core.Parser where\nimport Data.Attoparsec.Text (Parser, decimal)\nnumber :: Parser Int\nnumber = decimal\n' > core/src/Workflow/Core/Parser.hs
    repent
    typecheck
    if grep -x -- -package dist-penance/hie/*/flags; then
      echo "HLS got a package by name" >&2
      exit 1
    fi
    grep -q '^attoparsec-0\.14\.4-[A-Za-z0-9]*$' dist-penance/hie/workflow-core-*/flags
  '';

  files = check "files" (fixture "simple-lib") ''
    # A module that Cabal writes.
    sed -i "s/^\( *\)exposed-modules:.*/&\n\1other-modules: Paths_simple_lib, UsesPaths/" simple-lib.cabal
    printf 'module UsesPaths where\nimport Paths_simple_lib (version)\nused = version\n' > src/UsesPaths.hs
    repent
    typecheck

    # HLS knows a module added since without running it again.
    printf 'module Added where\nimport UsesPaths (used)\nadded = used\n' > src/Added.hs
    sed -i 's/UsesPaths/&, Added/' simple-lib.cabal
    typecheck
    grep -qxF "$PWD/simple-lib.cabal" dist-penance/hie/dependencies

    # One that has no source yet stops nothing, and is known once it has.
    sed -i 's/Added/&, Later/' simple-lib.cabal
    typecheck
    printf 'module Later where\nimport Added (added)\nlater = added\n' > src/Later.hs
    typecheck

    # While a dependency is not solved, HLS keeps the last arguments that worked.
    cp simple-lib.cabal solved.cabal
    cp -r dist-penance/hie "$TMPDIR/before"
    sed -i 's/^\( *\)build-depends:/&\n\1  array,/' simple-lib.cabal
    dist-penance/hie/repent hie --project . > /dev/null 2> unsolved.log
    grep -q 'dependencies of .lib. changed since the last solve; run .repent.' unsolved.log
    diff -r "$TMPDIR/before" dist-penance/hie
    typecheck
    mv solved.cabal simple-lib.cabal

    # Running it again replaces its own files.
    cp hie.yaml first.yaml
    repent
    cmp first.yaml hie.yaml

    # Also those of earlier versions, which listed the modules.
    printf '# Written by `repent`; run it again after changing a .cabal file\ncradle: {}\n' > hie.yaml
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
