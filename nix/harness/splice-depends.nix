# Only the libraries that a component's splices run provide their code to its
# compile; the others provide interfaces, so their code can change freely. The
# component declares them, or Penance finds them.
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

  # What Penance finds for the components with splices that declare nothing.
  found =
    src:
    lib.concatMap (package: map (component: component.spliceDepends or null) package.components) (
      map
        (
          package:
          package // { components = builtins.filter (component: component.needsFullDb) package.components; }
        )
        (penanceLib.lowerProject {
          inherit src;
          lockText = builtins.readFile (src + "/penance.lock");
        }).packages
    );
in
assert found ../../tests/fixtures/local-th-dependency == [ [ "local-th-producer" ] ];
# These only run `makeLenses`.
assert lib.unique (found ../../tests/bench/workflows/project) == [ [ ] ];
assert uses consumer (library project "helper").dbFull;
assert uses consumer (library project "plain").dbIface;
assert !(uses consumer (library project "plain").dbFull);
# `helper` runs it.
assert uses consumer (library project "other").dbFull;
pkgs.runCommand "penance-splice-depends-proof"
  {
    failed = import ./build-failure.nix pkgs (library undeclared "consumer");
  }
  (
    ''
      ${project.packages.consumer.components."exe:consumer"}/bin/consumer > "$out"
      printf '%s\n' 'helper and other' other plain | diff - "$out"
      # An undeclared library cannot be run by accident.
      grep -i helper "$failed/testBuildFailure.log"
      grep x-splice-depends "$failed/testBuildFailure.log"
    ''
    + lib.optionalString pkgs.stdenv.hostPlatform.isLinux ''
      # Only libraries that splices load have a shared copy of their code.
      ls ${(library project "helper").dbFull}/lib/*.so ${(library project "other").dbFull}/lib/*.so
      test -z "$(find ${(library project "plain").dbFull} ${consumer.dbFull} -name '*.so')"
    ''
  )
