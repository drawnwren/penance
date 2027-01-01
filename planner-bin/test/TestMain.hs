module Main (main) where

import Control.Exception (bracket, try)
import qualified Data.ByteString as BS
import Data.Functor.Identity (runIdentity)
import Data.List (isInfixOf, isPrefixOf)
import qualified Data.Map.Strict as Map
import Data.Maybe (fromMaybe)
import qualified Data.Set as Set
import Distribution.FieldGrammar (fieldGrammarKnownFieldList)
import Distribution.PackageDescription.FieldGrammar (buildInfoFieldGrammar)
import Distribution.PackageDescription.PrettyPrint (showGenericPackageDescription)
import Distribution.Parsec (simpleParsec)
import Distribution.Pretty (prettyShow)
import Distribution.Types.PackageName (mkPackageName)
import Distribution.Utils.Generic (fromUTF8BS)
import Distribution.Version (anyVersion, earlierVersion, mkVersion)
import Penance.Backpack
import Penance.Bench.Common (Metric (..), readMetric)
import Penance.Blake3 (hashHex)
import Penance.BoundRelaxation
import Penance.CabalLex (withoutFields)
import Penance.CabalPlan
  ( ExternalSource (..)
  , ExternalUnit (..)
  , LocalComponentUnit (..)
  , ResolvedPlan (..)
  , SdistHash (..)
  , decodeResolvedPlan
  , renderFlagAssignment
  , renderUnitId
  , withTemporaryDirectory
  )
import Penance.CabalProject
  ( CabalProject (..)
  , parseCabalProject
  , qualifyConstraintForAllScopes
  )
import Penance.CompileTime (extensionsOf, runsCode, sourcePragmas)
import Penance.Component (LockComponent (..), PackageLock (..), componentLabel, parsePackage, unsupportedFields)
import Penance.Dyndrv
  ( DerivationSpec (..)
  , DrvPath
  , StorePath
  , derivationJson
  , downstreamPlaceholderClearText
  , mergeInputs
  , parseDrvPath
  , parseStorePath
  )
import Penance.Error (PenanceError (..))
import Penance.GhcMakefile (ModuleDep (..), moduleGraphFromMakefile)
import Penance.Hie (installedIds)
import Penance.Json (Json (..), parseJson, renderJson, renderPrettyJson)
import qualified Penance.Json as Json
import Penance.List (replace)
import Penance.ModulePlan (PlannedModule (..), planModules)
import Penance.ProjectLowerer (lowerProject)
import Penance.Repent.Project (matchGlob, readProject, readProjectPackages)
import Penance.Repent.PackageSet
  ( PackageSet
  , decodePackageSet
  , extendPackageSetWithPlan
  , packageSetConstraints
  , packageSetFromPlan
  , packageSetHash
  , packageSetNix
  )
import Penance.Repent.Recipe (recipeHash, relaxedBoundsField)
import Penance.Sha256 (nixBase32Sha256, renderNixBase32Sha256)
import Penance.Types
  ( CompilerId (..)
  , IndexState (..)
  )
import Penance.Utf8 (decodeUtf8, encodeUtf8)
import Penance.Utf8.IO (readUtf8File, writeUtf8File)
import Paths_penance_planner (getDataFileName)
import SplicesTest (spliceTests)
import System.Directory (createDirectoryIfMissing, getTemporaryDirectory, removeFile, removePathForcibly)
import System.FilePath (replaceExtension, (</>))
import System.IO (hClose, openTempFile)
import Test.Tasty (TestTree, defaultMain, testGroup)
import Test.Tasty.HUnit ((@?=), assertBool, assertFailure, testCase)

main :: IO ()
main =
  defaultMain
    ( testGroup
        "penance"
        [ hashTests
        , jsonTests
        , utf8Tests
        , compileTimeTests
        , spliceTests
        , cabalProjectTests
        , repentProjectTests
        , configuredPackageTests
        , backpackTests
        , ghcMakefileTests
        , cabalPlanTests
        , packageSetTests
        , benchmarkTests
        , projectLowererTests
        , boundRelaxationTests
        , dyndrvTests
        ]
    )

hashTests :: TestTree
hashTests =
  testGroup
    "hashes"
    ( [ testCase ("SHA-256 " ++ show size ++ " bytes") $
          renderNixBase32Sha256 (nixBase32Sha256 (replicate size 'a')) @?= expected
      | (size, expected) <- sha256Vectors
      ]
        ++ [ testCase ("BLAKE3 " ++ show size ++ " bytes") $
              hashHex (replicate size 'a') @?= expected
          | (size, expected) <- blake3Vectors
          ]
    )

sha256Vectors :: [(Int, String)]
sha256Vectors =
  [ (3, "1w78gq8ay2cx5y7z4myz3adwhjlclpmm6jf2lmkv2p5hrxnqfd4q")
  , (55, "0623fc7r27lz3hj8w9d54nlv1scs5dgbd5ghr4pdjb8csgw90hwz")
  , (56, "12kkqrp6hw3rxy871phv1zi0qnaz1ypwdqzrssv4h2bgmjj3jm5k")
  , (57, "1ip8vy4nbv8bbigbgwjrkzq82yy8rhdazmidgzs3pssr8rr2sfzi")
  , (63, "0d1gviylbnpjzz3b85ngxrpg1qwqx9c0dv6r9b75pcbxbnh78gkx")
  , (64, "1sv88qaxydvkk6jhngdl3n2kkx09a8fvdy9sbk36vjz0gbz59q7z")
  , (119, "1yywhijymxsjz553zc8nx39dipygb6ix866zd8i0hp1s64fabsri")
  , (120, "07620kwmmigxxnm3mxx579l0s0kw99kv7qg8y055h2y769a36g9g")
  ]

blake3Vectors :: [(Int, String)]
blake3Vectors =
  [ (0, "af1349b9f5f9a1a6a0404dea36dcc9499bcb25c9adc112b7cc9a93cae41f3262")
  , (3, "30c0f9c6a167fc2a91285c85be7ea341569b3b39fcc5f77fd34534cade971d20")
  , (1024, "5a1c9e5d85d9898297037e8e24f69bb0e604a84c91c3b3ef4784a374812900d9")
  , (1025, "c59d2e12583df14d951e757a42f1734d355c8c5b1db6b6a33ab2bfabeed40c7d")
  , (2048, "11654ac17d073b0905429320fee0a34776cb5f10a9767287c70b627fc4f45539")
  , (3073, "45bfb0005f625b4dccd82d6b0b550cb0d3c0cf7f4033cdf7ff224036313a571d")
  ]

jsonTests :: TestTree
jsonTests =
  testGroup
    "JSON"
    [ testCase "valid number grammar" $
        parseJson "[-12.5e+3,0,1E-2]"
          @?= Right (JsonArray [JsonNumber "-12.5e+3", JsonNumber "0", JsonNumber "1E-2"])
    , testCase "rejects malformed numbers and keywords" $
        mapM_ assertRejected ["01", "1.", "1e", "-", "trueValue", "nul"]
    , testCase "rejects trailing commas but accepts empty containers" $ do
        mapM_ assertRejected ["[1,]", "[,]", "{\"a\":1,}", "{,}"]
        parseJson "[ [ ], { } ]" @?= Right (JsonArray [JsonArray [], JsonObject []])
    , testCase "round trips escaped strings" $
        let value = Json.object [("value", Json.string "line\n\x03bb")]
         in parseJson (renderJson value) @?= Right value
    , testCase "pretty output sorts object keys" $
        renderPrettyJson (Json.object [("z", Json.string "last"), ("a", Json.string "first")])
          @?= "{\n  \"a\": \"first\",\n  \"z\": \"last\"\n}"
    ]
  where
    assertRejected input =
      case parseJson input of
        Left _ -> pure ()
        Right value -> assertFailure ("accepted invalid JSON `" ++ input ++ "` as " ++ show value)

utf8Tests :: TestTree
utf8Tests =
  testGroup
    "UTF-8"
    [ testCase "lone surrogate encodes as U+FFFD" $
        encodeUtf8 ['\xd800'] @?= BS.pack [0xef, 0xbf, 0xbd]
    , testCase "decodes boundary sequences" $
        decodeUtf8 (BS.pack [0x24, 0xc2, 0xa2, 0xe2, 0x82, 0xac, 0xf0, 0x90, 0x8d, 0x88])
          @?= Right "$\xa2\x20ac\x10348"
    , testCase "rejects malformed and truncated sequences" $
        mapM_ assertUtf8Rejected
          [ [0x80]
          , [0xc0, 0x80]
          , [0xe0, 0x80, 0x80]
          , [0xed, 0xa0, 0x80]
          , [0xf4, 0x90, 0x80, 0x80]
          , [0xf0, 0x9f, 0x92]
          ]
    ]
  where
    assertUtf8Rejected bytes =
      case decodeUtf8 (BS.pack bytes) of
        Left _ -> pure ()
        Right value -> assertFailure ("accepted invalid UTF-8 as " ++ show value)

-- | Which modules make GHC run code. Component mode asks this for a component,
-- and module mode for each module.
compileTimeTests :: TestTree
compileTimeTests =
  testGroup
    "code at compile time"
    [ testCase "multiline LANGUAGE" $
        extensions "{-# LANGUAGE\n TemplateHaskell,\n QuasiQuotes #-}\nmodule A where\n" @?= ["TemplateHaskell", "QuasiQuotes"]
    , testCase "compact and lowercase pragma keyword" $
        extensions "{-#language TemplateHaskellQuotes #-}\n{-#LANGUAGE OverloadedStrings #-}" @?= ["TemplateHaskellQuotes", "OverloadedStrings"]
    , testCase "the extensions of the component come first" $
        extensionsOf ["-XCPP", "-Wall"] (pragmas "{-# LANGUAGE NoCPP #-}") @?= ["CPP", "NoCPP"]
    , testCase "splices, annotations and plugins run code" $ do
        [text | text <- running, not (runsCode [] (pragmas text))] @?= []
        [flag | flag <- ["-XTemplateHaskell", "-XQuasiQuotes", "-fplugin=Foo", "-fplugin"], not (runsCode [flag] mempty)] @?= []
    , testCase "other pragmas and flags do not" $ do
        runsCode ["-XOverloadedStrings", "-Wall", "-O2"] (pragmas "{-# LANGUAGE CPP #-}\n{-# OPTIONS_GHC -Wno-orphans #-}\n{-# INLINE foo #-}") @?= False
        runsCode [] (pragmas "module A where\n-- {-# LANGUAGE TemplateHaskell") @?= False
    , testCase "the modules of a program are planned in order, each by its own pragmas" $
        withTemporaryDirectory "penance-modules" $ \root -> do
          let source name = root </> name
          mapM_
            (uncurry writeFile)
            [ (source "Main.hs", "module Main where\nimport B\n")
            , (source "B.hs", "{-# LANGUAGE TemplateHaskell #-}\nmodule B where\nimport A\n")
            , (source "A.hs", "{-# LANGUAGE CPP #-}\nmodule A where\nforeign export ccall a :: Int\n")
            , ( source "deps.mk"
              , unlines ["Main.o : " ++ source "Main.hs", "Main.o : B.hi", "B.o : " ++ source "B.hs", "B.o : A.hi", "A.o : " ++ source "A.hs"]
              )
            ]
          planned <- planModules root [] (source "deps.mk")
          planned
            @?= [ PlannedModule {pmSource = source "A.hs", pmDeps = [], pmRunsCode = False, pmReadsFiles = True, pmWritesStubs = True}
                , PlannedModule {pmSource = source "B.hs", pmDeps = [source "A.hs"], pmRunsCode = True, pmReadsFiles = True, pmWritesStubs = False}
                , PlannedModule {pmSource = source "Main.hs", pmDeps = [source "B.hs"], pmRunsCode = False, pmReadsFiles = False, pmWritesStubs = False}
                ]
          withFlag <- planModules root ["-fplugin=Foo"] (source "deps.mk")
          map pmRunsCode withFlag @?= [True, True, True]
    ]
  where
    pragmas = sourcePragmas . encodeUtf8
    extensions = extensionsOf [] . pragmas
    running =
      [ "{-# LANGUAGE TemplateHaskell #-}"
      , "{-# LANGUAGE CPP, QuasiQuotes #-}"
      , "{-# OPTIONS_GHC -XTemplateHaskell #-}"
      , "{-# OPTIONS_GHC -Wall -fplugin=Foo #-}"
      , "{-# options_ghc -fplugin Foo #-}"
      , "{-# ann module (\"x\" :: String) #-}"
      ]

cabalProjectTests :: TestTree
cabalProjectTests =
  testGroup
    "cabal.project"
    [ projectFieldsTest
    , testCase "constraints without spaces are scoped by package name" $ do
        qualifyConstraintForAllScopes "text==2.1.2" @?= "any.text==2.1.2"
        qualifyConstraintForAllScopes "text>=2.1&&<2.2" @?= "any.text>=2.1&&<2.2"
        qualifyConstraintForAllScopes "setup.text==2.1.2" @?= "setup.text==2.1.2"
        qualifyConstraintForAllScopes "foo:setup.text==2.1.2" @?= "foo:setup.text==2.1.2"
    , testCase "colon-free sections are skipped without losing later fields" $
        projectPackages
          <$> parseCabalProject
            "package foo\n  flags: +bar\nprogram-options\n  ghc-options: -Wall\npackages: app\n"
            @?= Right ["app"]
    , testCase "only whole-line comments are stripped" $
        projectConstraints
          <$> parseCabalProject "  -- note\npackages: .\nconstraints: foo --bar\n"
            @?= Right ["foo --bar"]
    , testCase "settings that only Cabal would apply are named" $
        projectNotApplied
          <$> parseCabalProject
            "packages: .\noptimization: 2\ntests: True\npackage foo\n  flags: +bar\n  ghc-options:\n    -O2\n    -fllvm:x\nrepository r\n  url: u\nprogram-options\n  ghc-options: -Wall\n"
            @?= Right ["ghc-options", "ghc-options of package foo", "optimization"]
    ]

benchmarkTests :: TestTree
benchmarkTests =
  testGroup
    "benchmark tables"
    [ testCase "the workflows suite shows its total time" $
        metric "scenario backend repeat status eval_ms build_ms total_ms built" "no-op penance 3 ok 400 1100 1500 2"
          @?= Metric "no-op penance" "ok" "1.50s" "2"
    , testCase "the matrix suites show their wall time" $
        metric "run_id phase_id backend status wall_ms" "r1 M2-lib penance success 2340" @?= Metric "M2-lib penance" "success" "2.34s" "-"
    , testCase "an unknown column is a dash, not another column" $
        metric "scenario status duration" "a ok 7" @?= Metric "a" "ok" "-" "-"
    ]
  where
    metric header row = readMetric (words header) (words row)

projectFieldsTest :: TestTree
projectFieldsTest =
  testCase "shared project parser retains packages, index state, and solver constraints" $
    case parseCabalProject projectText of
      Left err -> assertFailure err
      Right project -> do
        projectPackages project @?= ["packages/*/*.cabal"]
        projectOptionalPackages project @?= ["tools/*"]
        projectIndexState project @?= Just "2026-02-01T00:00:00Z"
        projectConstraints project
          @?= [ "happy < 2"
              , "hashable == {1.4.7.0, 1.5.0.0}"
              , "text >= 2.1 && < 2.2"
              ]
        map qualifyConstraintForAllScopes (projectConstraints project)
          @?= [ "any.happy < 2"
              , "any.hashable == {1.4.7.0, 1.5.0.0}"
              , "any.text >= 2.1 && < 2.2"
              ]
        qualifyConstraintForAllScopes "setup.happy < 2" @?= "setup.happy < 2"
  where
    projectText =
      unlines
        [ "packages: packages/*/*.cabal"
        , "optional-packages: tools/*"
        , "index-state: 2026-02-01T00:00:00Z"
        , "constraints:"
        , "  text >= 2.1 && < 2.2,"
        , "  happy < 2,"
        , "  hashable == {1.4.7.0, 1.5.0.0}"
        ]

repentProjectTests :: TestTree
repentProjectTests =
  testCase "repent project glob matching handles stars and single characters" $ do
    matchGlob "packages/*" "packages/model" @?= True
    matchGlob "pkg-?.cabal" "pkg-a.cabal" @?= True
    matchGlob "pkg-?.cabal" "pkg-long.cabal" @?= False

configuredPackageTests :: TestTree
configuredPackageTests =
  testCase "lock components follow the solved flags and platform" $ do
    planText <- readUtf8File =<< getDataFileName "test/data/plan.json"
    let withFlag enabled =
          replace
            "\"id\": \"real-plan-fixture-0.1.0.0-inplace\","
            ("\"id\": \"real-plan-fixture-0.1.0.0-inplace\", \"flags\": {\"extra\": " ++ enabled ++ "},")
            planText
    modulesFor (withFlag "true") >>= (@?= ["Base", "Extra", "NotWindows"])
    modulesFor (withFlag "false") >>= (@?= ["Base", "NotWindows"])
  where
    compiler = CompilerId "ghc-9.0.2"
    modulesFor planText = do
      plan <- either assertFailure pure (decodeResolvedPlan compiler planText)
      temporary <- getTemporaryDirectory
      let root = temporary </> "penance-configured-package"
      bracket (createDirectoryIfMissing True root) (const (removePathForcibly root)) $ \_ -> do
        writeUtf8File (root </> "cabal.project") "packages: .\n"
        writeUtf8File (root </> "fixture.cabal") $
          unlines
            [ "cabal-version: 3.0"
            , "name: real-plan-fixture"
            , "version: 0.1.0.0"
            , "flag extra"
            , "  default: False"
            , "library"
            , "  exposed-modules: Base"
            , "  if flag(extra)"
            , "    other-modules: Extra"
            , "  if os(windows)"
            , "    other-modules: Windows"
            , "  else"
            , "    other-modules: NotWindows"
            , "executable skipped"
            , "  main-is: Main.hs"
            , "  buildable: False"
            ]
        packages <- readProject root >>= readProjectPackages compiler plan root
        pure (concatMap lockComponentModules (concatMap lockComponents packages))

backpackTests :: TestTree
backpackTests =
  testGroup
    "Backpack instantiations"
    [ testCase "each program gets the unit Cabal planned for its implementation" $ do
        links <- traverse (traverse (either assertFailure pure)) =<< linksFor "accepted" id
        [ (name, map instantiationUnitId (linkInstantiations link), map renameModules (linkRenames link))
          | (name, link) <- links
          , not (null (linkInstantiations link))
          ]
          @?= [ ("exe:list-user", [Just "backpack-multi-instance-0.1.0.0-inplace+BuuYa74wNjX6tJ7cFdiQHB"], [VisibleAs [("Impl.ListMap", "Data.MyAbstractMap")]])
              , ("exe:tagged-user", [Just "backpack-multi-instance-0.1.0.0-inplace+YGumknq2934iWM4UyEEtP"], [VisibleAs [("Impl.TaggedMap", "Data.MyAbstractMap")]])
              ]
    , testCase "a signature without an implementation is rejected" $ do
        links <- linksFor "rejected" (replace "Impl.ListMap as Data.MyAbstractMap" "Impl.ListMap as Other.Name")
        case lookup "exe:list-user" links of
          Just (Left message) -> assertBool message ("not solved" `isInfixOf` message)
          _ -> assertFailure "missing implementation was accepted"
    , testCase "`requires` fills a signature with a module of another name" $ do
        links <-
          linksFor "requires" . replace "(Impl.ListMap as Data.MyAbstractMap)" $
            "(Impl.ListMap as Chosen), backpack-multi-instance (UsesSignature as Renamed) requires (Data.MyAbstractMap as Chosen)"
        link <- maybe (assertFailure "no list-user") (either assertFailure pure) (lookup "exe:list-user" links)
        [(instantiationUnitId unit, instantiationModules unit) | unit <- linkInstantiations link]
          @?= [(Just "backpack-multi-instance-0.1.0.0-inplace+BuuYa74wNjX6tJ7cFdiQHB", Just [("UsesSignature", "Renamed")])]
    , testCase "`requires` must name a signature" $ do
        links <-
          linksFor "unknown-requires" . replace "(Impl.ListMap as Data.MyAbstractMap)" $
            "(Impl.ListMap as Data.MyAbstractMap), backpack-multi-instance requires (Typo as Data.MyAbstractMap)"
        case lookup "exe:list-user" links of
          Just (Left message) -> assertBool message ("not a signature" `isInfixOf` message)
          _ -> assertFailure "unknown signature was accepted"
    , testCase "`mixins` of an external library reach the compiler" $ do
        links <-
          linksFor "external" . replace "(Impl.ListMap as Data.MyAbstractMap)" $
            "(Impl.ListMap as Data.MyAbstractMap), base hiding (Prelude), base (Prelude as Base.Prelude)"
        link <- maybe (assertFailure "no list-user") (either assertFailure pure) (lookup "exe:list-user" links)
        [renameModules rename | rename <- linkRenames link, "base-" `isPrefixOf` renameUnitId rename]
          @?= [VisibleExcept ["Prelude"], VisibleAs [("Prelude", "Base.Prelude")]]
    ]
  where
    externalLibraries plan =
      [ ExternalLibrary (externalUnitName unit) (fromMaybe "lib" (externalUnitComponent unit)) (renderUnitId (externalUnitId unit))
      | unit <- resolvedExternalUnits plan
      ]
    linksFor label edit = do
      planText <- readUtf8File =<< getDataFileName "test/data/backpack/plan.json"
      cabalText <- readUtf8File =<< getDataFileName "test/data/backpack/backpack-multi-instance.cabal"
      let compiler = CompilerId "ghc-9.10.2"
      plan <- either assertFailure pure (decodeResolvedPlan compiler planText)
      temporary <- getTemporaryDirectory
      let root = temporary </> ("penance-backpack-" ++ label)
      bracket (createDirectoryIfMissing True root) (const (removePathForcibly root)) $ \_ -> do
        writeUtf8File (root </> "cabal.project") "packages: .\n"
        writeUtf8File (root </> "backpack-multi-instance.cabal") (edit cabalText)
        packages <- readProject root >>= readProjectPackages compiler plan root
        pure
          [ (name, componentLinks plan (externalLibraries plan) packages ("backpack-multi-instance", name))
          | name <- map (componentLabel) (concatMap lockComponents packages)
          ]

ghcMakefileTests :: TestTree
ghcMakefileTests =
  testGroup
    "ghc -M"
    [ testCase "real continuations, hs-boot, and escaped spaces" $ do
        templatePath <- getDataFileName "test/data/ghc-makefile.mk"
        root <- getDataFileName "test/data"
        template <- readUtf8File templatePath
        withTempContents (replace "@ROOT@" root template) $ \makefile -> do
          graph <- moduleGraphFromMakefile makefile
          map moduleSource graph
            @?= [ root ++ "/src/Boot.hs-boot"
                , root ++ "/src/Space Module.hs"
                , root ++ "/src/Consumer.hs"
                ]
    , testCase "reports dependency cycles" $
        withTempSource "module CycleA where\n" $ \sourceA ->
          withTempSource "module CycleB where\n" $ \sourceB -> do
            let objectA = replaceExtension sourceA "o"
                objectB = replaceExtension sourceB "o"
                hiA = replaceExtension sourceA "hi"
                hiB = replaceExtension sourceB "hi"
                makefileText =
                  unlines
                    [ objectA ++ ": " ++ sourceA ++ " " ++ hiB
                    , objectB ++ ": " ++ sourceB ++ " " ++ hiA
                    ]
            withTempContents makefileText $ \makefile -> do
              result <- try (moduleGraphFromMakefile makefile) :: IO (Either PenanceError [ModuleDep])
              case result of
                Left (GraphError message) -> assertBool message ("cycle in" `isInfixOf` message)
                Left other -> assertFailure ("expected GraphError, got " ++ show other)
                Right graph -> assertFailure ("cycle unexpectedly sorted: " ++ show graph)
    ]

cabalPlanTests :: TestTree
cabalPlanTests =
  testCase "decodes real cabal-install component-map and exe-depends variants" $ do
    path <- getDataFileName "test/data/plan.json"
    contents <- readUtf8File path
    case decodeResolvedPlan (CompilerId "ghc-9.0.2") contents of
      Left err -> assertFailure err
      Right plan -> do
        let units = resolvedExternalUnits plan
            locals = resolvedLocalComponents plan
            localRows =
              [ ( localUnitComponent unit
                , map renderUnitId (localUnitExternalDepends unit)
                , map renderUnitId (localUnitExternalExeDepends unit)
                )
              | unit <- locals
              ]
        map (prettyShow . externalUnitName) units
          @?= [ "Cabal"
              , "array"
              , "base"
              , "binary"
              , "bytestring"
              , "containers"
              , "deepseq"
              , "directory"
              , "filepath"
              , "ghc-bignum"
              , "ghc-boot-th"
              , "ghc-prim"
              , "hsc2hs"
              , "mtl"
              , "parsec"
              , "pretty"
              , "process"
              , "rts"
              , "template-haskell"
              , "text"
              , "time"
              , "transformers"
              , "unix"
              ]
        localRows
          @?= [ ("exe:real-plan-fixture", ["base-4.15.1.0"], [])
              , ("lib", ["base-4.15.1.0"], ["hsc2hs-0.68.10-251a7e45"])
              , ("setup", ["Cabal-3.4.1.0", "base-4.15.1.0"], [])
              ]
        case filter ((== "hsc2hs") . prettyShow . externalUnitName) units of
          [toolUnit] -> do
            renderUnitId (externalUnitId toolUnit) @?= "hsc2hs-0.68.10-251a7e45"
            renderFlagAssignment (externalUnitFlags toolUnit) @?= [("in-ghc-tree", False)]
            externalUnitComponent toolUnit @?= Just "exe:hsc2hs"
          _ -> assertFailure "fixture unexpectedly decoded without exactly one hsc2hs unit"

projectLowererTests :: TestTree
projectLowererTests =
  testGroup
    "project lowerer"
    [ testCase "reads component details from the .cabal file" $ do
        project <- either assertFailure pure (lower sources (lockWith [solvedLibrary]))
        let rendered = renderJson project
        mapM_
          (\expected -> assertBool rendered (expected `isInfixOf` rendered))
          [ "\"modules\":[\"Base\",\"NotWindows\"]"
          , "\"ghcOptions\":[\"-fno-code\"]"
          , "\"cppOptions\":[\"-DDEMO\"]"
          , "\"defaultLanguage\":\"GHC2021\""
          , "\"needsFullDb\":false"
          ]
    , testCase "keeps the order of source directories and extensions" $ do
        let written =
              Map.adjust
                ( replace "  hs-source-dirs: src\n" "  hs-source-dirs: src, gen\n  default-extensions: RebindableSyntax, ImplicitPrelude\n  extensions: LambdaCase\n"
                    . replace "cabal-version: 3.8" "cabal-version: 1.10\nbuild-type: Simple"
                    . replace "GHC2021" "Haskell2010"
                )
                "demo.cabal"
                sources
        project <- either assertFailure pure (lower written (lockWith [solvedLibrary]))
        let rendered = renderJson project
        mapM_
          (\expected -> assertBool rendered (expected `isInfixOf` rendered))
          [ "\"sourceDirs\":[\"src\",\"gen\"]"
          , "\"defaultExtensions\":[\"LambdaCase\",\"RebindableSyntax\",\"ImplicitPrelude\"]"
          ]
    , testCase "HLS gets the id of a library, not of its sublibrary" $
        Map.toList (installedIds (unlines ["name: z-a-z-a-internal", "version: 1.0", "id: a-1.0-x-a-internal", "name: a", "version: 1.0", "id: a-1.0-y"]))
          @?= [("a-1.0", "a-1.0-y"), ("z-a-z-a-internal-1.0", "a-1.0-x-a-internal")]
    , testCase "a projection keeps the settings besides the packages" $ do
        let settings =
              unlines
                ["packages:", "  one", "-- A comment does not end the list.", "  two", "constraints: foo ==1", "Optional-Packages : three", "  four", "allow-newer: a:b"]
        parseCabalProject (withoutFields ["packages", "optional-packages"] settings)
          @?= fmap (\project -> project {projectPackages = [], projectOptionalPackages = []}) (parseCabalProject settings)
    , testCase "reads every field that Cabal knows, or reports it" $ do
        let handled =
              words
                "asm-options asm-sources autogen-modules build-depends build-tool-depends build-tools buildable c-sources cc-options \
                \cmm-options cmm-sources cpp-options cxx-options cxx-sources default-extensions default-language extensions \
                \extra-framework-dirs extra-ghci-libraries extra-lib-dirs extra-libraries frameworks ghc-options hs-source-dir \
                \hs-source-dirs hsc2hs-options include-dirs includes install-includes ld-options mixins other-modules pkgconfig-depends"
            -- For other compilers and platforms, profiling, static programs, `cabal sdist`, or readers.
            noEffect =
              words
                "autogen-includes extra-lib-dirs-static extra-libraries-static ghc-prof-options ghc-prof-shared-options ghcjs-options \
                \ghcjs-prof-options ghcjs-prof-shared-options ghcjs-shared-options hugs-options jhc-options js-sources nhc98-options \
                \other-extensions other-languages"
        [ name
          | name <- map fromUTF8BS (fieldGrammarKnownFieldList buildInfoFieldGrammar)
          , name `notElem` handled ++ noEffect ++ map fst unsupportedFields
          ]
          @?= []
    , testCase "solved flags select conditional modules" $ do
        let flagged = replace "\"flags\":{}" "\"flags\":{\"extra\":true}" (renderJson (lockWith [solvedLibrary]))
        project <- either assertFailure pure (parseJson flagged >>= lower sources)
        assertBool (renderJson project) ("[\"Base\",\"Extra\",\"NotWindows\"]" `isInfixOf` renderJson project)
    , testCase "finds Template Haskell in module sources" $ do
        let withTh = Map.insert "src/Base.hs" "{-# LANGUAGE CPP, TemplateHaskell #-}\nmodule Base where\n" sources
        project <- either assertFailure pure (lower withTh (lockWith [solvedLibrary]))
        assertBool (renderJson project) ("\"needsFullDb\":true" `isInfixOf` renderJson project)
    , testCase "adding a module needs no new solve" $ do
        let edited = Map.adjust (replace "Base\n" "Base, Added\n") "demo.cabal" sources
        project <- either assertFailure pure (lower edited (lockWith [solvedLibrary]))
        assertBool (renderJson project) ("\"Added\"" `isInfixOf` renderJson project)
    , testCase "changed dependencies need a new solve" $
        rejects "the dependencies of `lib`" $
          lower (Map.adjust (replace "base >=4" "base >=4, text") "demo.cabal" sources) (lockWith [solvedLibrary])
    , testCase "changed components need a new solve" $
        rejects "the set of components" (lower sources (lockWith []))
    , testCase "a changed version needs a new solve" $
        rejects "the package name or version" $
          lower (Map.adjust (replace "version: 1\n" "version: 2\n") "demo.cabal" sources) (lockWith [solvedLibrary])
    , testCase "changed allow-newer entries need a new solve" $ do
        let project entries = Map.insert "cabal.project" ("packages: .\n" ++ entries) sources
            relaxed = Json.object [("allowNewer", Json.stringArray ["a:b"])]
            locked = replace "\"compiler\"" (init (drop 1 (renderJson relaxed)) ++ ",\"compiler\"") (renderJson (lockWith [solvedLibrary]))
        rejects "allow-newer" (lower (project "allow-newer: a:b\n") (lockWith [solvedLibrary]))
        rejects "allow-newer" (parseJson locked >>= lower (project ""))
        either assertFailure (const (pure ())) (parseJson locked >>= lower (project "allow-newer: a:b, a:b\n"))
    , testCase "splices run the declared packages, or any" $ do
        let declaring value = Map.adjust (replace "  build-depends:" ("  x-splice-depends: " ++ value ++ "\n  build-depends:")) "demo.cabal" sources
            render value = either assertFailure (pure . renderJson) (lower (declaring value) (lockWith [solvedLibrary]))
        undeclared <- either assertFailure (pure . renderJson) (lower sources (lockWith [solvedLibrary]))
        assertBool undeclared (not ("spliceDepends" `isInfixOf` undeclared))
        declared <- render "base, base"
        assertBool declared ("\"spliceDepends\":[\"base\"]" `isInfixOf` declared)
        rejects "`missing`, which is not in build-depends" (lower (declaring "base missing") (lockWith [solvedLibrary]))
    , testCase "a missing .cabal file is an error" $
        rejects "file not found" (lower Map.empty (lockWith [solvedLibrary]))
    , testCase "older locks are refused" $
        rejects "run `repent`" $
          parseJson (replace "penance/lock/3" "penance/lock/2" (renderJson (lockWith [solvedLibrary]))) >>= lower sources
    , testCase "sorts external units" $ do
        project <- either assertFailure pure (lower Map.empty (externalLock [bootUnit "unit-b" [], bootUnit "unit-a" []]))
        assertBool (renderJson project) $
          renderJson (Json.array [bootUnit "unit-a" [], bootUnit "unit-b" []]) `isInfixOf` renderJson project
    , testCase "rejects dangling unit-id edges" $
        rejects "missing-unit" (lower Map.empty (externalLock [bootUnit "unit-a" ["missing-unit"]]))
    , testCase "rejects duplicate units" $
        rejects "duplicate" (lower Map.empty (externalLock [bootUnit "unit-a" [], bootUnit "unit-a" []]))
    ]
  where
    lower files = runIdentity . lowerProject (\path -> pure (encodeUtf8 <$> Map.lookup path files))
    rejects expected result =
      case result of
        Left message -> assertBool message (expected `isInfixOf` message)
        Right project -> assertFailure ("unexpectedly lowered: " ++ renderJson project)
    externalLock units = lockFields [] units
    lockWith components =
      lockFields
        [ Json.object
            [ ("name", Json.string "demo")
            , ("version", Json.string "1")
            , ("path", Json.string ".")
            , ("cabalFile", Json.string "demo.cabal")
            , ("flags", Json.object [])
            , ("components", Json.array components)
            ]
        ]
        [bootUnit "base-4" []]
    lockFields packages units =
      Json.object
        [ ("schema", Json.string "penance/lock/3")
        , ("compiler", Json.string "ghc-9.10.2")
        , ("indexState", Json.string "2026-04-01T00:00:00Z")
        , ("platform", Json.object [("arch", Json.string "x86_64"), ("os", Json.string "linux")])
        , ("packages", Json.array packages)
        , ("instantiatedUnits", Json.array [])
        , ("externalUnits", Json.array units)
        ]
    solvedLibrary =
      Json.object
        [ ("name", Json.string "lib")
        , ("unitId", Json.string "demo-1-inplace")
        , ("dependencies", Json.stringArray ["base >=4"])
        , ("toolDependencies", Json.stringArray [])
        , ("externalDepends", Json.stringArray ["base-4"])
        , ("externalExeDepends", Json.stringArray [])
        ]
    sources =
      Map.fromList
        [ ("src/Base.hs", "module Base where\n")
        , ( "demo.cabal"
          , unlines
              [ "cabal-version: 3.8"
              , "name: demo"
              , "version: 1"
              , "flag extra"
              , "  default: False"
              , "library"
              , "  exposed-modules: Base"
              , "  hs-source-dirs: src"
              , "  build-depends: base >=4"
              , "  default-language: GHC2021"
              , "  ghc-options: -fno-code"
              , "  cpp-options: -DDEMO"
              , "  if flag(extra)"
              , "    other-modules: Extra"
              , "  if os(windows)"
              , "    other-modules: Windows"
              , "  else"
              , "    other-modules: NotWindows"
              ]
          )
        ]

boundRelaxationTests :: TestTree
boundRelaxationTests =
  testGroup
    "bound relaxation"
    [ testCase "reads scoped entries in any order, once each" $
        fmap (map renderAllowNewer . projectAllowNewer) (parseCabalProject "packages: .\nallow-newer:\n  b:x,\n  a-1.2:y,\n  b:x\nallow-newer: a:z\n")
          @?= Right ["a:z", "a-1.2:y", "b:x"]
    , testCase "none is Cabal's default" $
        fmap projectAllowNewer (parseCabalProject "packages: .\nallow-newer: none\nallow-older: none\n") @?= Right []
    , testGroup
        "refuses wider scopes, naming the line"
        [ testCase entry $ rejects ["line 4", entry] (parseCabalProject ("packages: .\nallow-newer:\n  a:b,\n  " ++ entry ++ "\n"))
        | entry <- ["all", "deepseq", "*:deepseq", "records-sop:*", "records-sop:^deepseq"]
        ]
    , testCase "refuses allow-older" $
        rejects ["line 2", "allow-older"] (parseCabalProject "packages: .\nallow-older: a:b\n")
    , testCase "drops only the named upper bounds" $ do
        generic <- package
        let ranges = map fst (upperBoundsOn deepseq generic)
        map prettyShow ranges @?= [">=1.3 && <1.5", ">=1.4 && <1.5"]
        relaxed <- either assertFailure pure (relaxBounds [(deepseq, ranges)] generic)
        upperBoundsOn deepseq relaxed @?= []
        let printed = showGenericPackageDescription relaxed
        mapM_
          (\expected -> assertBool printed (expected `isInfixOf` printed))
          ["deepseq >=1.3", "deepseq >=1.4", "ghc-prim >=0.5 && <0.11"]
    , testCase "refuses bounds other than the locked ones" $ do
        generic <- package
        rejects ["deepseq", "<1.4", "<1.5"] (relaxBounds [(deepseq, take 1 (parsedRanges "<1.4"))] generic)
    , testCase "recipes without relaxations keep their hash" $
        recipeHash [("x", True)] [] @?= take 12 (hashHex (renderJson (Json.object [("x", Json.bool True)])))
    , testCase "different relaxations give different recipes" $ do
        let bound version = RelaxedBound deepseq (mkVersion version) [(earlierVersion (mkVersion version), anyVersion)]
            hashes = map (recipeHash []) [[], [bound [1, 5]], [bound [1, 6]]]
        length (Set.fromList hashes) @?= 3
    ]
  where
    deepseq = mkPackageName "deepseq"
    parsedRanges = maybe [] pure . simpleParsec
    rejects expected result =
      case result of
        Left message -> mapM_ (\part -> assertBool message (part `isInfixOf` message)) (expected :: [String])
        Right _ -> assertFailure "unexpectedly accepted"
    package =
      either assertFailure pure . parsePackage . encodeUtf8 $
        unlines
          [ "cabal-version: 2.0"
          , "name: demo"
          , "version: 1"
          , "build-type: Simple"
          , "library"
          , "  exposed-modules: Demo"
          , "  default-language: Haskell2010"
          , "  build-depends: base, deepseq >=1.3 && <1.5, ghc-prim >=0.5 && <0.11"
          , "test-suite examples"
          , "  type: exitcode-stdio-1.0"
          , "  main-is: Main.hs"
          , "  default-language: Haskell2010"
          , "  build-depends: base, deepseq >=1.4 && <1.5"
          ]

packageSetTests :: TestTree
packageSetTests =
  testGroup
    "package set"
    [ testCase "canonical hash matches pure Nix" $ do
        packageSet <- readPackageSetFixture
        packageSetHash packageSet
          @?= "sha256:735e28f198652f2338e0f870c16e051de08d4ab4badd0e03ca78c93b619bb9c2"
        packageSetConstraints packageSet @?= ["any.StateVar==1.2.2"]
        assertBool "generated package set is not Nix" ("\"StateVar\" =" `isInfixOf` packageSetNix packageSet)
    , testCase "canonical hash matches pure Nix with relaxed bounds" $ do
        let bounds = [RelaxedBound (mkPackageName "deepseq") (mkVersion [1, 5, 1, 0]) [(earlierVersion (mkVersion [1, 5]), anyVersion)]]
            field = init (drop 1 (renderJson (Json.object (relaxedBoundsField bounds))))
            relaxed = replace "6e46dd10defc" (recipeHash [] bounds) (replace "\"flags\":{}" ("\"flags\":{}," ++ field) packageSetEvaluation)
        packageSet <- either assertFailure pure (decodePackageSet relaxed)
        packageSetHash packageSet
          @?= "sha256:51b36ed5e90411906e52b2f45445c2d9db6391f6d2e8f12cc95c581235219156"
    , testCase "rejects a recipe whose flag hash does not match its flags" $ do
        case decodePackageSet (replace "6e46dd10defc" "000000000000" packageSetEvaluation) of
          Left message -> assertBool message ("flagHash" `isInfixOf` message)
          Right _ -> assertFailure "accepted package set with a forged flag hash"
    , testCase "extends a shared set while preserving existing pins" $ do
        packageSet <- readPackageSetFixture
        plan <- readPlanFixture
        extended <- either assertFailure pure (extendPackageSetWithPlan packageSet plan)
        packageSetConstraints extended
          @?= ["any.StateVar==1.2.2", "any.hsc2hs==0.68.10"]
    , testCase "rejects a second source of a package it has" $ do
        packageSet <- readPackageSetFixture
        plan <- readPlanFixture
        let other unit =
              case externalUnitSource unit of
                HackageSdist url _ -> unit {externalUnitSource = HackageSdist url (SdistHash "sha256-other")}
                GhcBoot -> unit
        extended <- either assertFailure pure (extendPackageSetWithPlan packageSet plan)
        case extendPackageSetWithPlan extended plan {resolvedExternalUnits = map other (resolvedExternalUnits plan)} of
          Left message -> message @?= "package set contains two sources of `hsc2hs-0.68.10`"
          Right _ -> assertFailure "accepted a package set with two sources of hsc2hs"
    , testCase "units of one package share a recipe" $ do
        plan <- readPlanFixture
        let duplicated = plan {resolvedExternalUnits = concatMap (replicate 2) (resolvedExternalUnits plan)}
        case packageSetFromPlan (CompilerId "ghc-9.0.2") (IndexState "2026-02-01T00:00:00Z") Nothing duplicated of
          Left message -> assertFailure message
          Right packageSet -> packageSetConstraints packageSet @?= ["any.hsc2hs==0.68.10"]
    ]

readPackageSetFixture :: IO PackageSet
readPackageSetFixture = either assertFailure pure (decodePackageSet packageSetEvaluation)

packageSetEvaluation :: String
packageSetEvaluation =
  renderJson $
    Json.object
      [ ("compiler", Json.string "ghc-9.12.3")
      , ("indexState", Json.string "2026-02-01T00:00:00Z")
      , ( "packages"
        , Json.object
            [ ( "StateVar"
              , Json.object
                  [ ( "recipes"
                    , Json.object
                        [ ( "6e46dd10defc"
                          , Json.object
                              [ ("flagHash", Json.string "6e46dd10defc")
                              , ("flags", Json.object [])
                              , ("nixExpression", Json.string "StateVar-1.2.2-6e46dd10defc.nix")
                              , ( "sdist"
                                , Json.object
                                    [ ( "sha256"
                                      , Json.string "sha256-Xks52jlWVqWYJ7AoBQiq/ccDNXmLUOXW/VJZYCYlGCU="
                                      )
                                    , ( "url"
                                      , Json.string
                                          "https://hackage.haskell.org/package/StateVar-1.2.2/StateVar-1.2.2.tar.gz"
                                      )
                                    ]
                                )
                              ]
                          )
                        ]
                    )
                  , ("version", Json.string "1.2.2")
                  ]
              )
            ]
        )
      , ("schema", Json.string "penance/package-set/2")
      , ("stackage", Json.string "nightly-2026-03-27")
      ]

readPlanFixture :: IO ResolvedPlan
readPlanFixture = do
  path <- getDataFileName "test/data/plan.json"
  contents <- readUtf8File path
  either assertFailure pure (decodeResolvedPlan (CompilerId "ghc-9.0.2") contents)

bootUnit :: String -> [String] -> Json
bootUnit unitId dependencies =
  Json.object
    [ ("unitId", Json.string unitId)
    , ("name", Json.string unitId)
    , ("version", Json.string "1")
    , ("flags", Json.object [])
    , ("component", Json.JsonNull)
    , ("style", Json.string "global")
    , ("source", Json.string "ghc-boot")
    , ("depends", Json.stringArray dependencies)
    , ("exeDepends", Json.array [])
    , ("instantiatedWith", Json.object [])
    ]

dyndrvTests :: TestTree
dyndrvTests =
  testGroup
    "dynamic derivations"
    [ testCase "mergeInputs unions and sorts outputs by typed drv path" $
        withDyndrvPaths $ \drvA drvB _source ->
          mergeInputs [(drvB, ["out"]), (drvA, ["z", "a"]), (drvA, ["a"])]
            @?= Map.fromList [(drvA, ["a", "z"]), (drvB, ["out"])]
    , testCase "derivation JSON has version-4 typed input shape" $
        withDyndrvPaths $ \drvA _drvB source ->
          derivationJson
            DerivationSpec
              { derivationName = "typed-shape"
              , derivationSystem = "aarch64-darwin"
              , derivationBuilder = "/bin/sh"
              , derivationArgs = ["-c", "true"]
              , derivationEnv = [("name", Json.string "typed-shape")]
              , derivationInputDrvs = Map.fromList [(drvA, ["out"])]
              , derivationInputSrcs = [source]
              , derivationOutputs = [("out", Json.object [("method", Json.string "nar")])]
              }
            @?= Json.object
              [ ("name", Json.string "typed-shape")
              , ("system", Json.string "aarch64-darwin")
              , ("builder", Json.string "/bin/sh")
              , ("args", Json.array [Json.string "-c", Json.string "true"])
              , ("env", Json.object [("name", Json.string "typed-shape")])
              , ( "inputs"
                , Json.object
                    [ ( "drvs"
                      , Json.object
                          [ ( "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa-a.drv"
                            , Json.object
                                [ ("dynamicOutputs", Json.object [])
                                , ("outputs", Json.array [Json.string "out"])
                                ]
                            )
                          ]
                      )
                    , ("srcs", Json.array [Json.string "cccccccccccccccccccccccccccccccc-source"])
                    ]
                )
              , ("outputs", Json.object [("out", Json.object [("method", Json.string "nar")])])
              , ("version", JsonNumber "4")
              ]
    , testCase "placeholder cleartext names non-out outputs" $
        withDyndrvPaths $ \drvA _drvB _source ->
          downstreamPlaceholderClearText drvA "hi"
            @?= Right
              "nix-upstream-output:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa:a-hi"
    ]

withDyndrvPaths :: (DrvPath -> DrvPath -> StorePath -> IO ()) -> IO ()
withDyndrvPaths action =
  case
    ( parseDrvPath "/nix/store/aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa-a.drv"
    , parseDrvPath "/nix/store/bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb-b.drv"
    , parseStorePath "/nix/store/cccccccccccccccccccccccccccccccc-source"
    )
  of
    (Right drvA, Right drvB, Right source) -> action drvA drvB source
    values -> assertFailure ("typed path fixture failed to parse: " ++ show values)

withTempContents :: String -> (FilePath -> IO a) -> IO a
withTempContents = withTempNamedContents "penance-ghc-makefile.mk"

withTempSource :: String -> (FilePath -> IO a) -> IO a
withTempSource = withTempNamedContents "penance-cycle.hs"

withTempNamedContents :: FilePath -> String -> (FilePath -> IO a) -> IO a
withTempNamedContents template contents action =
  bracket create removeFile action
  where
    create = do
      directory <- getTemporaryDirectory
      (path, handle) <- openTempFile directory template
      hClose handle
      writeUtf8File path contents
      pure path
