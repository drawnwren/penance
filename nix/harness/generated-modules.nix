# Modules made by alex, happy, hsc2hs, c2hs and Cabal, and modules that read other files of
# the package while they compile, in both build modes.
{
  lib,
  pkgs,
  penanceLib,
  lockFile ? "penance.lock",
}:
let
  src = ../../tests/fixtures/generated-modules;
  lowered = penanceLib.lowerProject {
    inherit src;
    lockText = builtins.readFile (src + "/${lockFile}");
  };
  # The project after a change to the code, but not the interface, of the parser.
  # See backpack.nix for why this does not edit a copy.
  edited = lowered // {
    packages = map (
      package:
      package
      // {
        components = map (
          component:
          component
          // lib.optionalAttrs (component ? generated) {
            generated = map (
              generated:
              if generated.module == "Calc.Parser" then generated // { source = "edits/Parser.y"; } else generated
            ) component.generated;
          }
        ) package.components;
      }
    ) lowered.packages;
  };
  programWith =
    mode: lockOverride:
    (penanceLib.penanceProject {
      inherit src mode lockOverride;
      hackageNix = src + "/nix/penance-hackage";
    }).packages.generated-modules.components."exe:generated";
  whole = programWith "component" lowered;
  modular = programWith "module" lowered;
  modularEdited = programWith "module" edited;
  expected = pkgs.writeText "expected" ''
    42
    hello from a file
    True
    generated_modules 0.1.0.0: hello from a file
    module Example where
  '';
  c2hsIn =
    mode:
    (penanceLib.penanceProject {
      inherit mode lockFile;
      src = ../../tests/fixtures/c2hs-modules;
      hackageNix = ../../tests/fixtures/c2hs-modules/nix/penance-hackage;
    }).packages.c2hs-modules.components."exe:c2hs-modules";
  # Packages with `build-type: Configure` and `Custom`.
  setupIn =
    mode:
    (penanceLib.penanceProject {
      inherit mode lockFile;
      src = ../../tests/fixtures/custom-setup;
      hackageNix = null;
    }).packages.made.components."exe:made";
  setupOutput = "(${
    builtins.toJSON [
      "early"
      "late"
      "hook"
    ]
  },(42,7,43))";
in
{
  setup = lib.genAttrs [ "component" "module" ] (
    mode:
    pkgs.runCommand "penance-custom-setup-${mode}" { } ''
      ${setupIn mode}/bin/made | tee "$out" | diff ${pkgs.writeText "expected" "${setupOutput}\n"} -
    ''
  );

  component = pkgs.runCommand "penance-generated-modules" { } ''
    ${whole}/bin/generated | tee "$out" | diff ${expected} -
    test "$(${c2hsIn "component"}/bin/c2hs-modules)" = '([4,3],8)'
  '';

  module =
    assert modular ? planner;
    pkgs.runCommand "penance-generated-modules-dyndrv" { } ''
      mkdir "$out"
      ${modular}/bin/generated | tee "$out/before" | diff ${expected} -
      test "$(${c2hsIn "module"}/bin/c2hs-modules)" = '([4,3],8)'
      ${modularEdited}/bin/generated | tee "$out/after" | diff ${expected} -

      # Only the parser and the modules that import it name another derivation.
      modules() {
        grep -o '[a-z0-9]*-penance-dyndrv-module-[A-Za-z-]*\.drv' "$1" | sort -u
      }
      modules ${modular.planner} > before
      modules ${modularEdited.planner} > after
      comm -13 before after | sed 's/^[^-]*-penance-dyndrv-module-//' | sort | tee "$out/affected" \
        | diff <(printf '%s\n' Calc-Parser-hs.drv exe-Main-hs.drv src-Calc-hs.drv) -
    '';
}
