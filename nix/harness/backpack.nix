# Backpack beyond the basic fixture: what `mixins` can say, and what an edit
# rebuilds.
{
  lib,
  pkgs,
  penanceLib,
  repent,
  # For the checks that do not edit a project.
  lockFile ? "penance.lock",
}:
let
  mixinsIn =
    mode:
    penanceLib.penanceProject {
      inherit mode lockFile;
      src = ../../tests/fixtures/backpack-mixins;
      hackageNix = ../../tests/fixtures/backpack-mixins/nix/penance-hackage;
    };
  layersIn =
    mode:
    (penanceLib.penanceProject {
      inherit mode lockFile;
      src = ../../tests/fixtures/backpack-layers;
      hackageNix = null;
    }).packages.backpack-layers.components;

  src = ../../tests/fixtures/backpack-multi-instance;
  package = "backpack-multi-instance";
  lowered = penanceLib.lowerProject {
    inherit src;
    lockText = builtins.readFile (src + "/penance.lock");
  };
  # The outputs of the project after an edit. Reading an edited copy would need
  # import-from-derivation, so an edit replaces a component's source directory.
  outputsWith =
    edits:
    let
      project = penanceLib.penanceProject {
        inherit src;
        lockOverride = lowered // {
          packages = map (
            pkg:
            pkg
            // {
              components = map (
                component:
                component
                // lib.optionalAttrs (edits ? ${component.name}) { sourceDirs = [ edits.${component.name} ]; }
              ) pkg.components;
            }
          ) lowered.packages;
        };
      };
      inherit (project.packages.${package}) components;
      instance =
        program:
        components.lib.instantiate (
          builtins.head
            (lib.findFirst (component: component.name == program) null
              (builtins.head lowered.packages).components
            ).instantiations
        );
    in
    {
      signature = "${components.lib}";
      list-code = "${components."lib:list-map"}";
      list-interface = "${components."lib:list-map".iface}";
      list-instance = "${instance "exe:list-user"}";
      list-program = "${components."exe:list-user".compile}";
      tagged-code = "${components."lib:tagged-map"}";
      tagged-instance = "${instance "exe:tagged-user"}";
      tagged-program = "${components."exe:tagged-user".compile}";
    };
  before = outputsWith { };
  # Every output is content-addressed, so an unchanged path means that nothing
  # that depends on it is rebuilt.
  expectChanged =
    label: edits: changed:
    let
      after = outputsWith edits;
    in
    lib.concatStrings (
      lib.mapAttrsToList (name: path: ''
        expect ${label} ${name} ${
          if builtins.elem name changed then "changed" else "same"
        } ${path} ${after.${name}}
      '') before
    );
  checkMixins =
    mode:
    pkgs.runCommand "penance-backpack-mixins" { } ''
      ${(mixinsIn mode).packages.backpack-mixins.components."exe:mixins"}/bin/mixins > "$out"
      printf '%s\n' '(5,"hello!")' '(True,"hello!")' '([1,2,3],[1,2,3])' | diff - "$out"
    '';
  # Indefinite libraries that include each other, with three implementations.
  checkLayers =
    mode:
    let
      layers = layersIn mode;
    in
    assert mode == "component" || layers."exe:nested" ? planner;
    pkgs.runCommand "penance-backpack-layers" { } ''
      {
        ${layers."exe:local"}/bin/local
        ${layers."exe:nested"}/bin/nested
        ${layers."exe:bytes"}/bin/bytes
      } > "$out"
      printf '%s\n' '("low",6)' '("<low>",10)' '("low",6)' | diff - "$out"
    '';
in
{
  mixins = checkMixins "component";
  layers = checkLayers "component";
  # Module mode splits up the programs; the libraries are the same.
  modules = pkgs.linkFarm "penance-backpack-modules" {
    mixins = checkMixins "module";
    layers = checkLayers "module";
  };

  rebuildMatrix = pkgs.runCommand "penance-backpack-rebuild-matrix" { } ''
    failed=0
    expect() {
      local actual=same
      test "$4" = "$5" || actual=changed
      printf '%s\t%s\t%s\n' "$1" "$2" "$actual" >> "$out"
      if [ "$actual" != "$3" ]; then
        echo "after the $1 edit, $2 is $actual; expected $3: $4 $5" >&2
        failed=1
      fi
    }
    ${expectChanged "implementation-body" { "lib:list-map" = "edits/body"; } [ "list-code" ]}
    ${expectChanged "implementation-interface" { "lib:list-map" = "edits/interface"; } [
      "list-code"
      "list-interface"
      "list-instance"
    ]}
    ${expectChanged "signature" { lib = "edits/signature"; } [
      "signature"
      "list-instance"
      "tagged-instance"
    ]}
    test "$failed" = 0
  '';

  # `repent projection` with the tools of the development shell: Cabal builds
  # it, multi-repl loads all of it at once, and HLS checks the project's files.
  projection =
    let
      check =
        name: programs:
        let
          src = ../../tests/fixtures + "/${name}";
          project = penanceLib.penanceProject {
            inherit src;
            hackageNix = src + "/nix/penance-hackage";
          };
        in
        pkgs.runCommand "penance-projection-${name}"
          {
            nativeBuildInputs = [
              project.devShells.default.penanceGhc
              project.tools.haskell-language-server
              pkgs.cabal-install
              repent
            ];
          }
          ''
            cp -R ${src} project
            chmod -R u+w project
            cd project
            export HOME="$TMPDIR/home" CABAL_DIR="$TMPDIR/cabal"
            mkdir -p "$HOME" "$CABAL_DIR" "$out"
            touch "$CABAL_DIR/config"
            sources="$(find . -name '*.hs' -not -path './edits/*' | sort)"

            repent projection
            # It replaces its own files, but not those of the user.
            repent projection
            echo 'cradle: {}' > hie.yaml.user
            mv hie.yaml hie.yaml.generated
            mv hie.yaml.user hie.yaml
            if repent projection 2> refused; then
              echo "repent projection replaced a file it did not write" >&2
              exit 1
            fi
            grep -q 'hie.yaml exists' refused
            mv hie.yaml.generated hie.yaml

            cabal build --offline --project-file=cabal.project.projection all
            ${lib.concatMapStrings (program: ''
              "$(cabal list-bin --offline --project-file=cabal.project.projection ${program})" >> "$out/output"
            '') (builtins.attrNames programs)}
            printf '%s\n' ${lib.escapeShellArgs (builtins.attrValues programs)} | diff - "$out/output"

            echo ':quit' | cabal repl --offline --enable-multi-repl \
              --project-file=cabal.project.projection all > repl.log 2>&1 || { cat repl.log >&2; exit 1; }
            grep 'modules loaded' repl.log
            if grep 'error:' repl.log; then exit 1; fi

            # HLS runs GHCi through a script that needs /usr/bin/env, which the
            # sandbox lacks. The first run only writes that script.
            haskell-language-server typecheck $sources > /dev/null 2>&1 || true
            patchShebangs "$HOME/.cache/hie-bios"
            ${import ./hls-typecheck.nix}
            hls_typecheck $sources > "$out/hls"

            printf '\nbroken :: Int\nbroken = "no"\n' >> "$(echo "$sources" | head -n 1)"
            if hls_typecheck $sources > /dev/null 2>&1; then
              echo "HLS missed a type error" >&2
              exit 1
            fi
          '';
    in
    pkgs.linkFarm "penance-backpack-projection" {
      layers = check "backpack-layers" {
        "backpack-layers-exe-bytes:exe:bytes" = ''("low",6)'';
        "backpack-layers-exe-local:exe:local" = ''("low",6)'';
        "backpack-layers-exe-nested:exe:nested" = ''("<low>",10)'';
      };
      mixins = check "backpack-mixins" {
        "backpack-mixins-exe-mixins:exe:mixins" = ''
          (5,"hello!")
          (True,"hello!")
          ([1,2,3],[1,2,3])'';
      };
    };
}
