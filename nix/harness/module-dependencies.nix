# Module mode with a program in a nested package, whose library uses a Hackage
# package, another local package, a sublibrary, and splices.
{
  lib,
  pkgs,
  penanceLib,
  lockFile ? "penance.lock",
}:
let
  src = ../../tests/fixtures/module-dependencies;
  projectWith =
    mode: lockOverride:
    penanceLib.penanceProject {
      inherit src mode lockOverride;
      hackageNix = src + "/nix/penance-hackage";
      buildInputs = [ pkgs.zlib ];
      runtimeEnvironment.APP_SETTING = "default";
    };
  lowered = penanceLib.lowerProject {
    inherit src;
    lockText = builtins.readFile (src + "/${lockFile}");
  };
  # The same project after a change to the code, but not the interface, of
  # `render`. See backpack.nix for why this replaces a source directory.
  edited = lowered // {
    packages = map (
      package:
      package
      // {
        components = map (
          component:
          component
          // lib.optionalAttrs (package.name == "render" && component.name == "lib") {
            sourceDirs = [ "edits" ];
          }
        ) package.components;
      }
    ) lowered.packages;
  };
  programs = mode: (projectWith mode lowered).packages.app.components;
  modular = programs "module";
  whole = programs "component";
  editedProgram = (projectWith "module" edited).packages.app.components."exe:app";
in
assert builtins.all (name: modular.${name} ? planner) [
  "exe:app"
  "exe:app-c"
  "exe:app-strict"
];
pkgs.runCommand "penance-module-dependencies" { } ''
  mkdir "$out"
  printf '%s\n' '<hello>' '<SPLICED>' 7 > expected
  ${modular."exe:app"}/bin/app | tee "$out/app" | diff expected -
  ${modular."exe:app-strict"}/bin/app-strict | diff expected -
  ${whole."exe:app"}/bin/app | diff expected -
  ${editedProgram}/bin/app | diff expected -

  printf '%s\n' '<42>' 1 'Just "default"' > expected-c
  ${modular."exe:app-c"}/bin/app-c | diff expected-c -
  ${whole."exe:app-c"}/bin/app-c | diff expected-c -

  # After the edit only the module whose splice runs `render` has other inputs.
  # `Main` names that module's derivation, but gets the same interface from it,
  # so Nix does not run its compile again.
  modules() {
    grep -o '[a-z0-9]*-penance-dyndrv-module-[A-Za-z-]*\.drv' "$1" | sort -u
  }
  modules ${modular."exe:app".planner} > before
  modules ${editedProgram.planner} > after
  comm -13 before after | sed 's/^[^-]*-penance-dyndrv-module-//' | sort | tee "$out/affected" \
    | diff <(printf '%s\n' exe-Main-hs.drv src-App-Splice-hs.drv) -
''
