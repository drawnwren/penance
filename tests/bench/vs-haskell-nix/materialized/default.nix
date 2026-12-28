{
  pkgs = hackage: {
    packages = {
      ghc-bignum.revision = hackage.ghc-bignum."1.3".revisions.default;
      deepseq.revision = hackage.deepseq."1.5.1.0".revisions.default;
      base.revision = hackage.base."4.21.1.0".revisions.default;
      array.revision = hackage.array."0.5.8.0".revisions.default;
      ghc-internal.revision = hackage.ghc-internal."9.1203.0".revisions.default;
      template-haskell.revision = hackage.template-haskell."2.23.0.0".revisions.default;
      ghc-boot-th.revision = hackage.ghc-boot-th."9.12.3".revisions.default;
      ghc-prim.revision = hackage.ghc-prim."0.13.0".revisions.default;
      pretty.revision = hackage.pretty."1.1.3.6".revisions.default;
      containers.revision = hackage.containers."0.7".revisions.default;
      rts.revision = hackage.rts."1.0.2".revisions.default;
    };
    compiler = {
      version = "9.12.3";
      nix-name = "ghc9123";
      packages = {
        "ghc-boot-th" = "9.12.3";
        "pretty" = "1.1.3.6";
        "array" = "0.5.8.0";
        "ghc-prim" = "0.13.0";
        "template-haskell" = "2.23.0.0";
        "ghc-bignum" = "1.3";
        "rts" = "1.0.2";
        "deepseq" = "1.5.1.0";
        "containers" = "0.7";
        "ghc-internal" = "9.1203.0";
        "base" = "4.21.1.0";
      };
    };
  };
  extras = hackage: {
    packages = {
      penance-bench = ./.plan.nix/penance-bench.nix;
    };
  };
  modules = [
    {
      preExistingPkgs = [
        "ghc-bignum"
        "deepseq"
        "base"
        "array"
        "ghc-internal"
        "template-haskell"
        "ghc-boot-th"
        "ghc-prim"
        "pretty"
        "containers"
        "rts"
      ];
    }
    (
      { lib, ... }:
      {
        packages = {
          "penance-bench" = {
            flags = { };
          };
        };
      }
    )
    (
      { lib, ... }:
      {
        packages = {
          "penance-bench".components.library.planned = lib.mkOverride 900 true;
          "template-haskell".components.library.planned = lib.mkOverride 900 true;
          "penance-bench".components.benchmarks."penance-bench-benchmark".planned = lib.mkOverride 900 true;
          "array".components.library.planned = lib.mkOverride 900 true;
          "containers".components.library.planned = lib.mkOverride 900 true;
          "penance-bench".components.tests."penance-bench-test".planned = lib.mkOverride 900 true;
          "penance-bench".components.exes."penance-bench".planned = lib.mkOverride 900 true;
          "rts".components.library.planned = lib.mkOverride 900 true;
          "deepseq".components.library.planned = lib.mkOverride 900 true;
          "ghc-internal".components.library.planned = lib.mkOverride 900 true;
          "ghc-bignum".components.library.planned = lib.mkOverride 900 true;
          "pretty".components.library.planned = lib.mkOverride 900 true;
          "ghc-boot-th".components.library.planned = lib.mkOverride 900 true;
          "base".components.library.planned = lib.mkOverride 900 true;
          "ghc-prim".components.library.planned = lib.mkOverride 900 true;
        };
      }
    )
  ];
}
