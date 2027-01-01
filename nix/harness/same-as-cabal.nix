# Builds the programs of every fixture with Cabal and with Penance, and compares
# what they print. A field of a `.cabal` file that Penance ignores, or reads in
# another way than Cabal, shows here.
{
  lib,
  pkgs,
  penanceLib,
  mode,
}:
let
  fixtures = ../../tests/fixtures;
  # Cabal cannot build these without a package index.
  excluded = {
    c2hs-modules = "its preprocessor is a Hackage package";
    generated-modules = "its preprocessors are Hackage packages";
    multi-instance-external = "it uses a Hackage package twice, with different flags";
  };
  arguments = {
    foreign-code.buildInputs = [ pkgs.zlib ];
    module-dependencies.buildInputs = [ pkgs.zlib ];
    patched-dependency.overrides.records-sop.package =
      { previous, ... }:
      previous.overrideAttrs (old: {
        patches = old.patches or [ ] ++ [ ../../tests/fixtures/patched-dependency/records-sop.patch ];
      });
  };
  projectFor =
    name: mode:
    let
      src = fixtures + "/${name}";
      hackageNix = src + "/nix/penance-hackage";
    in
    penanceLib.penanceProject (
      {
        inherit src mode;
        hackageNix = if builtins.pathExists hackageNix then hackageNix else ../penance-hackage;
      }
      // arguments.${name} or { }
    );
  # By name, the paths of a project's executables.
  programsOf =
    project:
    lib.concatMapAttrs (
      _: package:
      lib.mapAttrs' (component: path: {
        name = lib.removePrefix "exe:" component;
        value = "${path}/bin/${lib.removePrefix "exe:" component}";
      }) (lib.filterAttrs (component: _: lib.hasPrefix "exe:" component) package.components)
    ) project.packages;
  outputsOf =
    programs:
    "${lib.concatStrings (
      lib.mapAttrsToList (program: path: ''
        echo ${lib.escapeShellArg "${program}:"}
        ${path}
      '') programs
    )}";

  compare =
    name:
    let
      project = projectFor name "component";
      programs = programsOf project;
      # As a user would, in the project's development shell.
      cabal = project.devShells.default.overrideAttrs (_: {
        name = "penance-${name}-cabal-output";
        phases = [ "buildPhase" ];
        buildPhase = ''
          cp -R ${fixtures + "/${name}"} project
          chmod -R u+w project
          cd project
          export HOME="$TMPDIR/home" CABAL_DIR="$TMPDIR/cabal"
          mkdir -p "$HOME" "$CABAL_DIR"
          : > "$CABAL_DIR/config"
          cabal build --offline -O0 ${
            lib.concatMapStringsSep " " (program: "exe:${program}") (builtins.attrNames programs)
          }
          {
            ${outputsOf (
              lib.mapAttrs (program: _: ''"$(cabal list-bin --offline -O0 exe:${program})"'') programs
            )}
          } > "$out"
        '';
      });
    in
    pkgs.runCommand "penance-${name}-same-as-cabal-${mode}" { } ''
      {
        ${outputsOf (programsOf (projectFor name mode))}
      } > "$out"
      diff ${cabal} "$out"
    '';

  names = builtins.filter (
    name: !(excluded ? ${name}) && builtins.pathExists (fixtures + "/${name}/penance.lock")
  ) (builtins.attrNames (builtins.readDir fixtures));
  hasPrograms = name: programsOf (projectFor name "component") != { };
in
pkgs.linkFarm "penance-same-as-cabal-${mode}" (
  lib.genAttrs (builtins.filter hasPrograms names) compare
)
