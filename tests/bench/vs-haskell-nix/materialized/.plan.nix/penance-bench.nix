{
  system,
  compiler,
  flags,
  pkgs,
  hsPkgs,
  pkgconfPkgs,
  errorHandler,
  config,
  ...
}:
{
  flags = { };
  package = {
    specVersion = "3.8";
    identifier = {
      name = "penance-bench";
      version = "0.1.0.0";
    };
    license = "MIT";
    copyright = "";
    maintainer = "";
    author = "";
    homepage = "";
    url = "";
    synopsis = "";
    description = "";
    buildType = "Simple";
    isLocal = true;
    detailLevel = "FullDetails";
    licenseFiles = [ ];
    dataDir = ".";
    dataFiles = [ ];
    extraSrcFiles = [ ];
    extraTmpFiles = [ ];
    extraDocFiles = [ ];
  };
  components = {
    "library" = {
      depends = [
        (hsPkgs."base" or (errorHandler.buildDepError "base"))
        (hsPkgs."containers" or (errorHandler.buildDepError "containers"))
        (hsPkgs."template-haskell" or (errorHandler.buildDepError "template-haskell"))
      ];
      buildable = true;
      modules = [
        "Bench/Api"
        "Bench/App"
        "Bench/Config"
        "Bench/Generated"
        "Bench/Model"
        "Bench/Render"
        "Bench/Route"
        "Bench/Store"
        "Bench/TH"
        "Bench/Text"
      ];
      hsSourceDirs = [ "src" ];
    };
    exes = {
      "penance-bench" = {
        depends = [
          (hsPkgs."base" or (errorHandler.buildDepError "base"))
          (hsPkgs."penance-bench" or (errorHandler.buildDepError "penance-bench"))
        ];
        buildable = true;
        hsSourceDirs = [ "app" ];
        mainPath = [ "Main.hs" ];
      };
    };
    tests = {
      "penance-bench-test" = {
        depends = [
          (hsPkgs."base" or (errorHandler.buildDepError "base"))
          (hsPkgs."penance-bench" or (errorHandler.buildDepError "penance-bench"))
        ];
        buildable = true;
        hsSourceDirs = [ "test" ];
        mainPath = [ "Main.hs" ];
      };
    };
    benchmarks = {
      "penance-bench-benchmark" = {
        depends = [
          (hsPkgs."base" or (errorHandler.buildDepError "base"))
          (hsPkgs."penance-bench" or (errorHandler.buildDepError "penance-bench"))
        ];
        buildable = true;
        hsSourceDirs = [ "bench" ];
      };
    };
  };
}
// rec {
  src = pkgs.lib.mkDefault ../.;
}
