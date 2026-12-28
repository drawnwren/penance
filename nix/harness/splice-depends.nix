# Only the libraries a component declares for its splices provide their code to
# its compile; the others provide interfaces, so their code can change freely.
{
  lib,
  pkgs,
  penanceLib,
  lockFile ? "penance.lock",
}:
let
  src = ../../tests/fixtures/splice-depends;
  lockText = builtins.readFile (src + "/${lockFile}");
  project = penanceLib.penanceProject {
    inherit src;
    lockOverride = builtins.fromJSON lockText;
  };
  library = project: name: project.packages.${name}.components.lib;
  uses =
    consumer: input:
    lib.hasInfix (builtins.unsafeDiscardStringContext (toString input)) (
      builtins.unsafeDiscardStringContext consumer.buildCommand
    );
  consumer = library project "consumer";

  # The same project, claiming that its splices run nothing.
  lowered = penanceLib.lowerProject {
    inherit src lockText;
  };
  undeclared = penanceLib.penanceProject {
    inherit src;
    lockOverride = lowered // {
      packages = map (
        package:
        package
        // {
          components = map (
            component: if component ? spliceDepends then component // { spliceDepends = [ ]; } else component
          ) package.components;
        }
      ) lowered.packages;
    };
  };
in
assert uses consumer (library project "helper").dbFull;
assert uses consumer (library project "plain").dbIface;
assert !(uses consumer (library project "plain").dbFull);
assert !(uses consumer (library project "other").dbFull);
pkgs.runCommand "penance-splice-depends-proof"
  {
    failed = pkgs.testers.testBuildFailure (library undeclared "consumer");
  }
  ''
    ${project.packages.consumer.components."exe:consumer"}/bin/consumer > "$out"
    printf '%s\n' 'helper and other' other plain | diff - "$out"
    # An undeclared library cannot be run by accident.
    grep -i helper "$failed/testBuildFailure.log"
  ''
