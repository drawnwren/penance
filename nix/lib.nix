{
  lib,
  pkgs,
  plannerWasm ? ./planner.wasm,
  penancePlanner ? null,
  repent ? null,
}:

let
  # Every file below takes what it needs from here, whichever file defines it.
  scope = {
    inherit
      lib
      penancePlanner
      pkgs
      repent
      ;
    lowerProject = import ./shim.nix { inherit lib plannerWasm; };
    packageSetup = import ./setup.nix scope;
    generatedSourceDirs = import ./preprocess.nix scope;
    componentContext = import ./component.nix scope;
    buildLocalLibrary = import ./library-builder.nix scope;
    buildLocalProgram = import ./program-builder.nix scope;
    buildModuleProgram = import ./module-builder.nix scope;
  }
  // import ./names.nix scope
  // import ./compiler.nix scope
  // import ./package-set.nix scope
  // import ./hackage.nix scope
  // import ./sources.nix scope
  // import ./libraries.nix scope
  // import ./shells.nix scope
  // import ./project.nix scope;
in
{
  inherit (scope)
    ifaceCanonicalizerFor
    parallelMakeFlags
    penanceProject
    ;
  lowerProject = arguments: (scope.lowerProject arguments).project;
  packageSet = scope.packageSetFor;
}
