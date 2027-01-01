# A build that must fail, as a package with its log. The log differs from run to
# run. As a content-addressed output it would conflict with the one on record
# when it is built again, after the garbage collector deleted the first.
pkgs: build: pkgs.testers.testBuildFailure (build.overrideAttrs { __contentAddressed = false; })
