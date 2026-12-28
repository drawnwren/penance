-- | Regenerates the sources of the workflow benchmark project.
--
-- > runghc tests/bench/workflows/Generate.hs tests/bench/workflows/project
--
-- The output is committed. The project is sized like a small service: four
-- packages, 120 library modules, records with derived JSON instances, some
-- Template Haskell lenses, and servant API types. Modules have no export list
-- so the benchmark can append exports, and each carries one "bench-salt-0"
-- literal that a body-only edit replaces.
module Main (main) where

import Control.Monad (forM_)
import Data.List (intercalate, nub)
import System.Directory (createDirectoryIfMissing)
import System.Environment (getArgs)
import System.FilePath (takeDirectory, (</>))

data Layer = Layer
  { layerName :: String
  , layerCount :: Int
  , layerBelow :: Maybe Layer
  , layerServant :: Bool
  }

core, domain, api, server :: Layer
core = Layer "Core" 40 Nothing False
domain = Layer "Domain" 35 (Just core) False
api = Layer "Api" 25 (Just domain) True
server = Layer "Server" 20 (Just api) False

main :: IO ()
main = do
  [root] <- getArgs
  createDirectoryIfMissing True root
  writeFile (root </> "cabal.project") projectFile
  forM_ [core, domain, api, server] $ \layer -> do
    let path = root </> packageDir layer </> "workflow-" ++ packageDir layer ++ ".cabal"
    createDirectoryIfMissing True (takeDirectory path)
    writeFile path (cabalFile layer)
  createDirectoryIfMissing True (root </> "server" </> "app")
  writeFile (root </> "server" </> "app" </> "Main.hs") mainModule
  forM_ [core, domain, api, server] $ \layer ->
    forM_ [1 .. layerCount layer] $ \n -> do
      let path = root </> packageDir layer </> "src" </> "Workflow" </> layerName layer </> modName n ++ ".hs"
      createDirectoryIfMissing True (takeDirectory path)
      writeFile path (renderModule layer n)

projectFile :: String
projectFile =
  unlines
    [ "packages:"
    , "  core"
    , "  domain"
    , "  api"
    , "  server"
    , ""
    , "index-state: 2026-02-01T00:00:00Z"
    ]

cabalFile :: Layer -> String
cabalFile layer =
  unlines $
    [ "cabal-version: 3.0"
    , "name: workflow-" ++ packageDir layer
    , "version: 0.1.0.0"
    , "build-type: Simple"
    , "license: NONE"
    , ""
    ]
      ++ (if isServer then ["flag verbose", "  description: Print an extra summary", "  default: False", "  manual: True", ""] else [])
      ++ [ "library"
         , "  hs-source-dirs: src"
         , "  default-language: Haskell2010"
         , "  exposed-modules:"
         ]
      ++ ["    " ++ qualifiedName layer n | n <- [1 .. layerCount layer]]
      ++ ["  build-depends:"]
      ++ dependencyLines
        ( ["base >=4.20 && <5", "aeson", "containers", "lens", "text"]
            ++ ["servant" | layerServant layer]
            ++ ["workflow-" ++ packageDir below | Just below <- [layerBelow layer]]
        )
      ++ ( if isServer
            then
              [ ""
              , "executable workflow-server"
              , "  main-is: Main.hs"
              , "  hs-source-dirs: app"
              , "  default-language: Haskell2010"
              , "  if flag(verbose)"
              , "    cpp-options: -DVERBOSE"
              , "  build-depends:"
              ]
                ++ dependencyLines ["base >=4.20 && <5", "text", "workflow-server"]
            else []
         )
  where
    isServer = layerName layer == "Server"
    dependencyLines names = map (\name -> "    " ++ name ++ ",") (init names) ++ ["    " ++ last names]

mainModule :: String
mainModule =
  unlines
    [ "{-# LANGUAGE CPP, OverloadedStrings #-}"
    , ""
    , "module Main (main) where"
    , ""
    , "import qualified Data.Text.IO as Text"
    , "import Workflow.Server.M01 (summaryServer01)"
    , "import Workflow.Server.M20 (summaryServer20)"
    , ""
    , "main :: IO ()"
    , "main = do"
    , "#ifdef VERBOSE"
    , "  Text.putStrLn \"verbose\""
    , "#endif"
    , "  Text.putStrLn summaryServer01"
    , "  Text.putStrLn summaryServer20"
    ]

packageDir :: Layer -> String
packageDir layer = case layerName layer of
  "Core" -> "core"
  "Domain" -> "domain"
  "Api" -> "api"
  _ -> "server"

modName :: Int -> String
modName n = "M" ++ pad n

pad :: Int -> String
pad n = if n < 10 then '0' : show n else show n

qualifiedName :: Layer -> Int -> String
qualifiedName layer n = "Workflow." ++ layerName layer ++ "." ++ modName n

-- Every module reaches module 1 of its layer, directly or through a chain, so
-- Core.M01 is the project's hub and the last Server module is a leaf.
importsOf :: Layer -> Int -> [(Layer, Int)]
importsOf layer n =
  [(layer, m) | m <- nub [n - 1 | n `mod` 5 /= 1] ++ [n `div` 5 + 1 | n > 5, n `mod` 5 == 1] ++ [1 | n > 1, n `mod` 5 == 1], m < n]
    ++ [(below, 1 + (n * 3) `mod` layerCount below) | Just below <- [layerBelow layer]]

renderModule :: Layer -> Int -> String
renderModule layer n =
  unlines $
    ["{-# LANGUAGE DataKinds #-}" | layerServant layer]
      ++ ["{-# LANGUAGE DeriveGeneric #-}", "{-# LANGUAGE OverloadedStrings #-}"]
      ++ ["{-# LANGUAGE TemplateHaskell #-}" | useTH]
      ++ ["{-# LANGUAGE TypeOperators #-}" | layerServant layer]
      ++ ["", "module " ++ qualifiedName layer n ++ " where", ""]
      ++ ["import Control.Lens (makeLenses)" | useTH]
      ++ [ "import Data.Aeson (FromJSON, ToJSON)"
         , "import qualified Data.Map.Strict as Map"
         , "import Data.Text (Text)"
         , "import qualified Data.Text as Text"
         , "import GHC.Generics (Generic)"
         ]
      ++ ["import Servant.API" | layerServant layer]
      ++ ["import qualified " ++ qualifiedName l m | (l, m) <- deps]
      ++ [ ""
         , "data " ++ ty ++ " = " ++ ty
         , "  { _" ++ var ++ "Id :: Int"
         , "  , _" ++ var ++ "Name :: Text"
         , "  , _" ++ var ++ "Tags :: [Text]"
         , "  , _" ++ var ++ "Totals :: Map.Map Text Int"
         , "  , _" ++ var ++ "Parent :: Maybe Int"
         , "  }"
         , "  deriving (Eq, Show, Generic)"
         , ""
         , "instance FromJSON " ++ ty
         , ""
         , "instance ToJSON " ++ ty
         , ""
         , "data " ++ ty ++ "Event"
         , "  = " ++ ty ++ "Created " ++ ty
         , "  | " ++ ty ++ "Renamed Int Text"
         , "  | " ++ ty ++ "Tagged Int [Text]"
         , "  | " ++ ty ++ "Removed Int"
         , "  deriving (Eq, Show, Generic)"
         , ""
         , "instance FromJSON " ++ ty ++ "Event"
         , ""
         , "instance ToJSON " ++ ty ++ "Event"
         ]
      ++ (if useTH then ["", "makeLenses ''" ++ ty] else [])
      ++ [ ""
         , "default" ++ ty ++ " :: " ++ ty
         , "default" ++ ty ++ " ="
         , "  " ++ ty
         , "    { _" ++ var ++ "Id = " ++ show n
         , "    , _" ++ var ++ "Name = \"bench-salt-0\""
         , "    , _" ++ var ++ "Tags = [" ++ intercalate ", " (map summaryRef deps) ++ "]"
         , "    , _" ++ var ++ "Totals = Map.fromList [(\"weight\", weight" ++ suffix ++ ")]"
         , "    , _" ++ var ++ "Parent = Nothing"
         , "    }"
         , ""
         , "apply" ++ ty ++ " :: " ++ ty ++ "Event -> " ++ ty ++ " -> " ++ ty
         , "apply" ++ ty ++ " event value = case event of"
         , "  " ++ ty ++ "Created new -> new"
         , "  " ++ ty ++ "Renamed key name | key == _" ++ var ++ "Id value -> value {_" ++ var ++ "Name = Text.strip name}"
         , "  " ++ ty ++ "Tagged key tags | key == _" ++ var ++ "Id value -> value {_" ++ var ++ "Tags = tags <> _" ++ var ++ "Tags value}"
         , "  " ++ ty ++ "Removed key | key == _" ++ var ++ "Id value -> value {_" ++ var ++ "Parent = Nothing}"
         , "  _ -> value"
         , ""
         , "weight" ++ suffix ++ " :: Int"
         , "weight" ++ suffix ++ " = " ++ intercalate " + " (show n : map weightRef deps)
         , ""
         , "summary" ++ suffix ++ " :: Text"
         , "summary" ++ suffix ++ " = Text.intercalate \":\" [_" ++ var ++ "Name default" ++ ty ++ ", Text.pack (show weight" ++ suffix ++ ")]"
         ]
      ++ ( if layerServant layer
            then
              [ ""
              , "type " ++ ty ++ "Api ="
              , "  \"" ++ var ++ "\" :> Get '[JSON] [" ++ ty ++ "]"
              , "    :<|> \"" ++ var ++ "\" :> Capture \"id\" Int :> Get '[JSON] " ++ ty
              , "    :<|> \"" ++ var ++ "\" :> ReqBody '[JSON] " ++ ty ++ "Event :> Post '[JSON] " ++ ty
              ]
            else []
         )
  where
    suffix = layerName layer ++ pad n
    ty = "Rec" ++ suffix
    var = "rec" ++ suffix
    useTH = n `mod` 5 == 0
    deps = importsOf layer n
    ref prefix (l, m) = qualifiedName l m ++ "." ++ prefix ++ layerName l ++ pad m
    summaryRef = ref "summary"
    weightRef = ref "weight"
