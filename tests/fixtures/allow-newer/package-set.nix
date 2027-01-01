{
  "compiler" = "ghc-9.12.3";
  "indexState" = "2026-04-01T00:00:00Z";
  "packages" = {
    "generics-sop" = {
      "recipes" = {
        "6e46dd10defc" = {
          "flagHash" = "6e46dd10defc";
          "flags" = { };
          "nixExpression" = "generics-sop-0.5.1.4-6e46dd10defc.nix";
          "sdist" = {
            "sha256" = "sha256-YWocIXYJdGn5UU522Xn//bwS1Wn0T9Ad6xQ3fHiIeX4=";
            "url" = "https://hackage.haskell.org/package/generics-sop-0.5.1.4/generics-sop-0.5.1.4.tar.gz";
          };
        };
      };
      "version" = "0.5.1.4";
    };
    "records-sop" = {
      "recipes" = {
        "3e13e67be647" = {
          "flagHash" = "3e13e67be647";
          "flags" = { };
          "nixExpression" = "records-sop-0.1.1.1-3e13e67be647.nix";
          "sdist" = {
            "sha256" = "sha256-rebJkI6zRxj9HGphIWwHfJANB2MY8/1kETzlXAwmNQs=";
            "url" = "https://hackage.haskell.org/package/records-sop-0.1.1.1/records-sop-0.1.1.1.tar.gz";
          };
          "relaxedBounds" = [
            {
              "dependency" = "deepseq";
              "selectedVersion" = "1.5.1.0";
              "ranges" = [
                {
                  "original" = ">=1.3 && <1.5";
                  "relaxed" = ">=1.3";
                }
                {
                  "original" = ">=1.4 && <1.5";
                  "relaxed" = ">=1.4";
                }
              ];
            }
            {
              "dependency" = "ghc-prim";
              "selectedVersion" = "0.13.0";
              "ranges" = [
                {
                  "original" = ">=0.5 && <0.11";
                  "relaxed" = ">=0.5";
                }
              ];
            }
          ];
        };
      };
      "version" = "0.1.1.1";
    };
    "sop-core" = {
      "recipes" = {
        "6e46dd10defc" = {
          "flagHash" = "6e46dd10defc";
          "flags" = { };
          "nixExpression" = "sop-core-0.5.0.2-6e46dd10defc.nix";
          "sdist" = {
            "sha256" = "sha256-h7/9IlS5je2CLUSfzRwz29dNLOlr8156ZxSrxaIpcmU=";
            "url" = "https://hackage.haskell.org/package/sop-core-0.5.0.2/sop-core-0.5.0.2.tar.gz";
          };
        };
      };
      "version" = "0.5.0.2";
    };
    "th-abstraction" = {
      "recipes" = {
        "6e46dd10defc" = {
          "flagHash" = "6e46dd10defc";
          "flags" = { };
          "nixExpression" = "th-abstraction-0.7.2.0-6e46dd10defc.nix";
          "sdist" = {
            "sha256" = "sha256-lGZUvNjqLf99AFgGGGGoyJi+mt3yDJLTz6U7Z55zdiI=";
            "url" = "https://hackage.haskell.org/package/th-abstraction-0.7.2.0/th-abstraction-0.7.2.0.tar.gz";
          };
        };
      };
      "version" = "0.7.2.0";
    };
  };
  "schema" = "penance/package-set/2";
  "stackage" = null;
}
