-- | Module mode: emit one content-addressed derivation per module, and one that
-- links the program. This runs in a builder that may call Nix.
module Penance.Dyndrv
  ( emitModules
  , DrvPath
  , StorePath
  , DerivationSpec (..)
  , derivationJson
  , mergeInputs
  , parseDrvPath
  , parseStorePath
  , renderDrvPath
  , renderStorePath
  , downstreamPlaceholderClearText
  )
where

import Control.Monad (foldM)
import Data.List (intercalate, isPrefixOf, isSuffixOf, nub, sort, sortOn, stripPrefix)
import qualified Data.ByteString as ByteString
import qualified Data.ByteString.Char8 as ByteString.Char8
import qualified Data.Map.Strict as Map
import Data.Maybe (mapMaybe, maybeToList)
import qualified Data.Set as Set
import Penance.Error (throwGraphError, throwJsonError, throwNixError)
import Penance.Json (Json (..), array, object, renderJson, string)
import qualified Penance.Json as Json
import Penance.Json.Decode (Fields, asObject, asString, optionalString, requiredArray, requiredBool, requiredString)
import Penance.List (trim)
import Penance.ModulePlan (PlannedModule (..), planModules)
import qualified Penance.Sha256 as Sha256
import Penance.Utf8.IO (readUtf8File, writeUtf8File)
import System.Exit (ExitCode (..))
import System.FilePath ((</>), takeFileName)
import System.Process (readProcessWithExitCode)

-- | What `nix/module-builder.nix` says about a program.
data Settings = Settings
  { settingsSystem :: String
  , settingsNix :: FilePath
  , settingsBash :: FilePath
  , settingsPath :: String
  , settingsProgram :: String
  , settingsRunProgram :: Bool
  , settingsTools :: [DrvPath]
  , -- | The store paths that the GHC flags name, for modules that see only the
    -- interfaces of other packages, and for those that run their code.
    settingsIfaceInputs :: [StorePath]
  , settingsFullInputs :: [StorePath]
  , settingsLibraryPath :: String
  , -- | The package's other files, for modules that may read them.
    settingsFiles :: StorePath
  , -- | Compiles the sources in other languages to objects in `$out`.
    settingsForeignScript :: Maybe StorePath
  , settingsLinkInputs :: [StorePath]
  }

decodeSettings :: Json -> Either String Settings
decodeSettings value = do
  fields <- asObject "settings" value
  Settings
    <$> requiredString "system" fields
    <*> requiredString "nix" fields
    <*> requiredString "bash" fields
    <*> requiredString "path" fields
    <*> requiredString "program" fields
    <*> requiredBool "runProgram" fields
    <*> parsedPaths parseDrvPath "tools" fields
    <*> parsedPaths parseStorePath "ifaceInputs" fields
    <*> parsedPaths parseStorePath "fullInputs" fields
    <*> requiredString "libraryPath" fields
    <*> (requiredString "files" fields >>= parseStorePath)
    <*> (optionalString "foreignScript" fields >>= traverse parseStorePath)
    <*> parsedPaths parseStorePath "linkInputs" fields
  where
    parsedPaths :: (FilePath -> Either String a) -> String -> Fields -> Either String [a]
    parsedPaths parse name = requiredArray name (\item -> asString name item >>= parse)

-- | What the package's dependencies add to a compile: GHC flags, and the store
-- paths those flags name.
data PackageContext = PackageContext
  { contextFlags :: [String]
  , contextInputs :: [StorePath]
  }

-- | Only modules that run dependency code see it. The others see interfaces, so
-- a change in a dependency's code does not recompile them.
data PackageContexts = PackageContexts
  { ifaceContext :: PackageContext
  , fullContext :: PackageContext
  }


isBoot :: PlannedModule -> Bool
isBoot planned = any (`isSuffixOf` pmSource planned) [".hs-boot", ".lhs-boot"]

-- | An output of a derivation that is not built yet, with the text that Nix
-- replaces by its path.
data Output = Output
  { outputDrv :: DrvPath
  , outputName :: String
  , outputPath :: String
  }

data BuiltModule = BuiltModule
  { builtPlan :: PlannedModule
  , -- | Nothing for an `hs-boot` file.
    builtObject :: Maybe Output
  , -- | Only for modules that others import.
    builtIface :: Maybe Output
  }

newtype StorePath = StorePath FilePath
  deriving (Eq, Ord, Show)

newtype DrvPath = DrvPath FilePath
  deriving (Eq, Ord, Show)

renderStorePath :: StorePath -> FilePath
renderStorePath (StorePath path) = path

renderDrvPath :: DrvPath -> FilePath
renderDrvPath (DrvPath path) = path

parseStorePath :: FilePath -> Either String StorePath
parseStorePath path
  | "/nix/store/" `isPrefixOf` path = Right (StorePath path)
  | otherwise = Left ("expected a Nix store path, got: " ++ path)

parseDrvPath :: FilePath -> Either String DrvPath
parseDrvPath path
  | ".drv" `isSuffixOf` path = DrvPath . renderStorePath <$> parseStorePath path
  | otherwise = Left ("expected a Nix derivation path, got: " ++ path)

data DerivationSpec = DerivationSpec
  { derivationName :: String
  , derivationSystem :: String
  , derivationBuilder :: FilePath
  , derivationArgs :: [String]
  , derivationEnv :: [(String, Json)]
  , derivationInputDrvs :: Map.Map DrvPath [String]
  , derivationInputSrcs :: [StorePath]
  , derivationOutputs :: [(String, Json)]
  }
  deriving (Eq, Show)

-- | Plans the program whose sources, flags and output of @ghc -M@ are in the
-- directory @work@, and writes the derivation that links it to @out@.
emitModules :: FilePath -> FilePath -> FilePath -> IO ()
emitModules settingsFile work out = do
  contents <- readUtf8File settingsFile
  settings <- either (throwJsonError . (("failed to parse " ++ settingsFile ++ ": ") ++)) pure (Json.parseJson contents >>= decodeSettings)
  ifaceFlags <- readLines (work </> "ghc-flags.txt")
  modules <- planModules (work </> "source") ifaceFlags (work </> "module-deps.mk")
  fullFlags <- readLines (work </> "full-ghc-flags.txt")
  linkFlags <- readLines (work </> "link-flags.txt")
  let contexts =
        PackageContexts
          { ifaceContext = PackageContext ifaceFlags (settingsIfaceInputs settings)
          , fullContext = PackageContext fullFlags (settingsFullInputs settings)
          }
      graph =
        ModuleGraph
          { graphModules = Map.fromList [(pmSource planned, planned) | planned <- modules]
          , graphImported = Set.fromList (concatMap pmDeps modules)
          , graphNeedsDynamic =
              Set.unions [transitiveDependencies graph planned | planned <- modules, pmRunsCode planned]
          }
  built <- Map.elems <$> foldM (emitModule settings contexts (work </> "source") graph) Map.empty modules
  foreignObjects <- traverse (emitForeign settings built) (settingsForeignScript settings)
  program <- emitProgram settings (fullContext contexts) linkFlags (mapMaybe builtObject built ++ maybeToList foreignObjects)
  readUtf8File (renderDrvPath (outputDrv program)) >>= writeUtf8File out
  where
    readLines path = filter (not . null) . lines <$> readUtf8File path

data ModuleGraph = ModuleGraph
  { graphModules :: Map.Map FilePath PlannedModule
  , graphImported :: Set.Set FilePath
  , -- | Modules whose code a splice may run.
    graphNeedsDynamic :: Set.Set FilePath
  }

transitiveDependencies :: ModuleGraph -> PlannedModule -> Set.Set FilePath
transitiveDependencies graph root = go Set.empty (pmDeps root)
  where
    go seen [] = seen
    go seen (source : rest)
      | source `Set.member` seen = go seen rest
      | otherwise =
          let nested = maybe [] pmDeps (Map.lookup source (graphModules graph))
           in go (Set.insert source seen) (nested ++ rest)

emitModule :: Settings -> PackageContexts -> FilePath -> ModuleGraph -> Map.Map FilePath BuiltModule -> PlannedModule -> IO (Map.Map FilePath BuiltModule)
emitModule settings contexts sourceRoot graph built planned = do
  sourceText <- runNix settings ["store", "add-path", sourcePath]
  source <- either throwNixError pure (parseStorePath sourceText)
  -- The copy above has no references. A generated source that names other store
  -- paths, as `Paths_` does, needs its original among the inputs, or programs
  -- would use those paths without depending on them.
  originals <- case generatedRoot sourcePath of
    Nothing -> pure []
    Just root -> do
      namesPaths <- not . ByteString.null . snd . ByteString.breakSubstring (ByteString.Char8.pack "/nix/store/") <$> ByteString.readFile sourcePath
      if namesPaths then (: []) <$> either throwNixError pure (parseStorePath root) else pure []
  direct <- traverse lookupDependency (pmDeps planned)
  -- GHC loads the defining interface of every type it meets while checking an
  -- import, so compiles need the transitive interfaces, not just direct ones.
  -- Rebuild cutoff is unaffected: canonical interface hashes already cover the
  -- dependency interfaces.
  transitive <- traverse lookupDependency (Set.toAscList (transitiveDependencies graph planned))
  directIfaces <- traverse requireIface direct
  ifaces <- traverse requireIface transitive
  let inputs = source : originals ++ moduleFiles ++ contextInputs context
      variables = [("src", renderStorePath source)]
      objects = if needsDynamic then mapMaybe builtObject transitive else []
  if isBoot planned
    then do
      iface <- addScript settings ifaceName "hi" variables ifaces inputs (bootIfaceScript (contextFlags context) planned moduleFiles ifaces)
      pure (insert BuiltModule {builtPlan = planned, builtObject = Nothing, builtIface = Just iface})
    else do
      compiled <-
        addScript settings ("penance-dyndrv-module-" ++ moduleName) "o" variables (ifaces ++ objects) inputs $
          objectScript settings (contextFlags context) planned needsDynamic moduleFiles ifaces objects
      iface <-
        if pmSource planned `Set.member` graphImported graph
          then Just <$> addScript settings ifaceName "hi" [("real_o", outputPath compiled)] (compiled : directIfaces) [] (ifaceScript directIfaces)
          else pure Nothing
      pure (insert BuiltModule {builtPlan = planned, builtObject = Just compiled, builtIface = iface})
  where
    sourcePath = sourceRoot </> pmSource planned
    moduleName = sanitizeName (withoutStorePath (pmSource planned))
    ifaceName = "penance-dyndrv-iface-" ++ moduleName
    needsDynamic = pmRunsCode planned || pmSource planned `Set.member` graphNeedsDynamic graph
    context = (if pmRunsCode planned then fullContext else ifaceContext) contexts
    moduleFiles = [settingsFiles settings | pmReadsFiles planned]
    insert result = Map.insert (pmSource planned) result built
    lookupDependency dependency =
      case Map.lookup dependency built of
        Just value -> pure value
        Nothing -> throwGraphError ("module plan is not topologically sorted: " ++ pmSource planned ++ " depends on missing " ++ dependency)
    requireIface dependency =
      case builtIface dependency of
        Just iface -> pure iface
        Nothing -> throwGraphError ("module plan omitted a required interface dependency while building " ++ pmSource planned)

-- | Sources in other languages. Only a module with a `foreign export` affects them.
emitForeign :: Settings -> [BuiltModule] -> StorePath -> IO Output
emitForeign settings built script =
  addScript settings "penance-dyndrv-foreign" "out" [("stubs", unwords (map outputPath stubs))] stubs [script] $
    [". " ++ shellQuote (renderStorePath script)]
  where
    stubs = [output | entry <- built, pmWritesStubs (builtPlan entry), Just output <- [builtObject entry]]

emitProgram :: Settings -> PackageContext -> [String] -> [Output] -> IO Output
emitProgram settings context linkFlags unsorted =
  addScript settings "penance-bench-dyndrv-assemble" "out" [] objects (nub (settingsLinkInputs settings ++ contextInputs context)) $
    [ bashArray "ghc_flags" (contextFlags context)
    , bashArray "module_o_dirs" (map outputPath objects)
    , bashArray "link_flags" linkFlags
    , "mkdir -p \"$out/bin\""
    , "for module_o in \"${module_o_dirs[@]}\"; do"
    , "  find \"$module_o\" -name '*.o' ! -name '*.dyn_o' -type f"
    , "done | sort > \"$TMPDIR/objects\""
    , "test -s \"$TMPDIR/objects\""
    , -- As in `nix/program-builder.nix`.
      "ghc \"${link_flags[@]}\" \"${ghc_flags[@]}\" -fclear-plugins $(cat \"$TMPDIR/objects\") -o \"" ++ program ++ "\""
    ]
      ++ ["\"" ++ program ++ "\" > \"$out/output.txt\"" | settingsRunProgram settings]
      ++ ["echo " ++ shellQuote "assembled penance-bench-dyndrv" ++ " >&2"]
  where
    objects = sortOn outputDrv unsorted
    program = "$out/bin/" ++ settingsProgram settings

ifaceScript :: [Output] -> [String]
ifaceScript dependencies =
  [ "compiler_version=$(ghc --numeric-version)"
  , "iface_version=$(printf '%s' \"$compiler_version\" | tr -d .)"
  , "case \"$iface_version\" in ''|*[!0-9]*) echo \"penance-dyndrv: cannot derive interface version from GHC $compiler_version\" >&2; exit 1;; esac"
  , "mkdir -p \"$hi\""
  , "while IFS= read -r artifact; do"
  , "  rel=\"${artifact#$real_o/}\""
  , "  mkdir -p \"$hi/$(dirname \"$rel\")\""
  , "  penance-iface-canon --input \"$artifact\" --output \"$hi/$rel\" --expect-version \"$iface_version\""
      ++ " --drop-dependent-file-prefix object-build/"
      ++ concatMap (\dependency -> " --dependency-interface " ++ shellQuote (outputPath dependency)) dependencies
  , "done < <(find \"$real_o\" -name '*.hi' -type f | sort)"
  , "test -n \"$(find \"$hi\" -name '*.hi' -type f -print -quit)\""
  ]

bootIfaceScript :: [String] -> PlannedModule -> [StorePath] -> [Output] -> [String]
bootIfaceScript flags planned files ifaces =
  stageFiles files
    ++ stageInterfaces flags ifaces
    ++ ["ghc \"${module_flags[@]}\" -c \"$src\""]
    ++ keepArtifacts "hi" ["*.hi-boot", "*.dyn_hi-boot"]
    ++ [ "test -n \"$(find \"$hi\" -name '*.hi-boot' -type f -print -quit)\""
       , compiledMessage planned
       ]

objectScript :: Settings -> [String] -> PlannedModule -> Bool -> [StorePath] -> [Output] -> [Output] -> [String]
objectScript settings flags planned needsDynamic files ifaces objects =
  stageFiles files
    ++ stageInterfaces flags ifaces
    ++ [ bashArray "dep_o_dirs" (map outputPath objects)
       , "for dep_o in \"${dep_o_dirs[@]}\"; do"
       , "  while IFS= read -r artifact; do"
       , "    rel=\"${artifact#$dep_o/}\""
       , "    mkdir -p \"object-build/$(dirname \"$rel\")\""
       , "    cp \"$artifact\" \"object-build/$rel\""
       , "  done < <(find \"$dep_o\" \\( -name '*.o' -o -name '*.dyn_o' -o -name '*.dyn_hi' \\) -type f | sort)"
       , "  chmod -R u+w object-build"
       , "done"
       ]
    ++ ["module_flags+=(-dynamic-too)" | needsDynamic]
    ++ [ "export LD_LIBRARY_PATH=" ++ libraryPath ++ " DYLD_LIBRARY_PATH=" ++ libraryPath
       | pmRunsCode planned
       , not (null (settingsLibraryPath settings))
       ]
    ++ [ "find object-build -type f | sort > \"$TMPDIR/staged-artifacts\""
       , "ghc \"${module_flags[@]}\" -c \"$src\""
       ]
    ++ keepArtifacts "o" ["*.o", "*.hi", "*.dyn_o", "*.dyn_hi", "*_stub.h"]
    ++ [ "test -n \"$(find \"$o\" -name '*.o' -type f -print -quit)\""
       , compiledMessage planned
       ]
  where
    libraryPath = shellQuote (settingsLibraryPath settings)

-- | GHC runs in the package's directory, so that relative paths work.
stageFiles :: [StorePath] -> [String]
stageFiles files =
  ["cp -R " ++ shellQuote (renderStorePath path) ++ "/. . && chmod -R u+w ." | path <- files]

-- | Defines `module_flags`, which compile into `object-build`.
stageInterfaces :: [String] -> [Output] -> [String]
stageInterfaces flags ifaces =
  [ bashArray "module_flags" flags
  , bashArray "dep_hi_dirs" (map outputPath ifaces)
  , "mkdir -p object-build"
  , "module_flags+=(-odir object-build -hidir object-build -outputdir object-build)"
  , "for dep_hi in \"${dep_hi_dirs[@]}\"; do"
  , "  cp -R \"$dep_hi\"/. object-build/"
  , "  chmod -R u+w object-build"
  , "  module_flags+=(\"-i$dep_hi\")"
  , "done"
  , ": > \"$TMPDIR/staged-artifacts\""
  ]

-- | Copies what GHC added to `object-build` to an output.
keepArtifacts :: String -> [String] -> [String]
keepArtifacts output patterns =
  [ "mkdir -p \"$" ++ output ++ "\""
  , "while IFS= read -r artifact; do"
  , "  rel=\"${artifact#object-build/}\""
  , "  mkdir -p \"$" ++ output ++ "/$(dirname \"$rel\")\""
  , "  cp \"$artifact\" \"$" ++ output ++ "/$rel\""
  , "done < <(comm -13 \"$TMPDIR/staged-artifacts\" <(find object-build \\( "
      ++ intercalate " -o " ["-name " ++ shellQuote pattern' | pattern' <- patterns]
      ++ " \\) -type f | sort))"
  ]

compiledMessage :: PlannedModule -> String
compiledMessage planned = "echo " ++ shellQuote ("compiled penance-dyndrv-module " ++ pmSource planned) ++ " >&2"

-- | Adds a content-addressed derivation with one output that runs a Bash script.
addScript :: Settings -> String -> String -> [(String, String)] -> [Output] -> [StorePath] -> [String] -> IO Output
addScript settings name output variables dependencies sources script = do
  text <- runCommandTrim (settingsNix settings) ["derivation", "add"] (renderJson json ++ "\n")
  drv <- either throwNixError pure (parseDrvPath text)
  clearText <- either throwNixError pure (downstreamPlaceholderClearText drv output)
  pure Output {outputDrv = drv, outputName = output, outputPath = hashedPath clearText}
  where
    json =
      derivationJson
        DerivationSpec
          { derivationName = name
          , derivationSystem = settingsSystem settings
          , derivationBuilder = settingsBash settings
          , derivationArgs = ["-euc", unlines ("set -euo pipefail" : script)]
          , derivationEnv =
              [ (key, string value)
              | (key, value) <-
                  [ ("builder", settingsBash settings)
                  , ("name", name)
                  , ("system", settingsSystem settings)
                  , ("PATH", settingsPath settings)
                  , (output, hashedPath ("nix-output:" ++ output))
                  ]
                    ++ variables
              ]
          , derivationInputDrvs =
              mergeInputs ([(tool, ["out"]) | tool <- settingsTools settings] ++ [(outputDrv item, [outputName item]) | item <- dependencies])
          , derivationInputSrcs = sources
          , derivationOutputs = [(output, object [("method", string "nar"), ("hashAlgo", string "sha256")])]
          }
    hashedPath text = "/" ++ Sha256.renderNixBase32Sha256 (Sha256.nixBase32Sha256 text)

derivationJson :: DerivationSpec -> Json
derivationJson spec =
  object
    [ ("name", string (derivationName spec))
    , ("system", string (derivationSystem spec))
    , ("builder", string (derivationBuilder spec))
    , ("args", array (map string (derivationArgs spec)))
    , ("env", object (derivationEnv spec))
    , ( "inputs"
      , object
          [ ("drvs", inputDrvsJson (derivationInputDrvs spec))
          , ("srcs", array (map (string . takeFileName . renderStorePath) (sort (derivationInputSrcs spec))))
          ]
      )
    , ("outputs", object (derivationOutputs spec))
    , ("version", JsonNumber "4")
    ]

inputDrvsJson :: Map.Map DrvPath [String] -> Json
inputDrvsJson inputDrvs =
  object
    [ ( takeFileName (renderDrvPath drv)
      , object
          [ ("dynamicOutputs", object [])
          , ("outputs", array (map string outputs))
          ]
      )
    | (drv, outputs) <- Map.toAscList inputDrvs
    ]

mergeInputs :: [(DrvPath, [String])] -> Map.Map DrvPath [String]
mergeInputs =
  Map.map Set.toAscList . foldr insertOne Map.empty
  where
    insertOne (drv, outputs) =
      Map.insertWith Set.union drv (Set.fromList outputs)

downstreamPlaceholderClearText :: DrvPath -> String -> Either String String
downstreamPlaceholderClearText drv output = do
  (hashPart, drvName) <- parseDrvStorePath drv
  let pathName =
        if output == "out" then drvName else drvName ++ "-" ++ output
  pure ("nix-upstream-output:" ++ hashPart ++ ":" ++ pathName)

parseDrvStorePath :: DrvPath -> Either String (String, String)
parseDrvStorePath drv =
  case break (== '-') (takeFileName path) of
    (hashPart, '-' : rest)
      | ".drv" `isSuffixOf` rest ->
          Right (hashPart, dropSuffix ".drv" rest)
    _ ->
      Left ("expected a /nix/store hash-name.drv path, got: " ++ path)
  where
    path = renderDrvPath drv

runNix :: Settings -> [String] -> IO String
runNix settings args = runCommandTrim (settingsNix settings) args ""

runCommandTrim :: FilePath -> [String] -> String -> IO String
runCommandTrim command args stdinText = do
  (exitCode, stdoutText, stderrText) <-
    readProcessWithExitCode command args stdinText
  case exitCode of
    ExitSuccess -> pure (trim stdoutText)
    ExitFailure code ->
      throwNixError
        ( intercalate
            "\n"
            [ "command failed with exit " ++ show code ++ ": " ++ unwords (command : args)
            , stderrText
            ]
        )

bashArray :: String -> [String] -> String
bashArray name values =
  name ++ "=(\n" ++ concatMap (\value -> "  " ++ shellQuote value ++ "\n") values ++ ")"

shellQuote :: String -> String
shellQuote value =
  "'" ++ concatMap quoteChar value ++ "'"
  where
    quoteChar '\'' = "'\\''"
    quoteChar ch = [ch]

-- | The store path that a generated source is in.
generatedRoot :: FilePath -> Maybe FilePath
generatedRoot path = ("/nix/store/" ++) . takeWhile (/= '/') <$> stripPrefix "/nix/store/" path

-- | Generated sources are store paths, whose hash must not end up in the names
-- of derivations.
withoutStorePath :: FilePath -> FilePath
withoutStorePath path =
  case stripPrefix "/nix/store/" path of
    Just rest -> drop 1 (dropWhile (/= '/') rest)
    Nothing -> path

sanitizeName :: String -> String
sanitizeName =
  map sanitizeChar
  where
    sanitizeChar ch
      | ch >= 'A' && ch <= 'Z' = ch
      | ch >= 'a' && ch <= 'z' = ch
      | ch >= '0' && ch <= '9' = ch
      | otherwise = '-'

dropSuffix :: String -> String -> String
dropSuffix suffix value
  | suffix `isSuffixOf` value = take (length value - length suffix) value
  | otherwise = value

