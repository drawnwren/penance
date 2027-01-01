-- | The modules Cabal itself writes for a package.
module Penance.Autogen
  ( cabalModules
  , dataDirMarker
  )
where

import Data.Either (partitionEithers)
import Data.List (intercalate)
import Distribution.Package (packageName, packageVersion)
import Distribution.PackageDescription (PackageDescription (..))
import Distribution.Pretty (prettyShow)
import Distribution.Utils.ShortText (fromShortText)
import Distribution.Version (versionNumbers)

-- | Stands for the directory with the package's `data-files`.
dataDirMarker :: String
dataDirMarker = "@PENANCE_DATA_DIR@"

-- | Out of the modules without a source: those that Cabal writes, with their
-- text, and those that are missing.
cabalModules :: PackageDescription -> [String] -> ([(String, String)], [String])
cabalModules description names =
  partitionEithers [maybe (Right name) (Left . (,) name) (cabalModule description name) | name <- names]

-- | The text of `Paths_pkg` or `PackageInfo_pkg`, if that is what the name is.
cabalModule :: PackageDescription -> String -> Maybe String
cabalModule description name
  | name == "Paths_" ++ identifier = Just paths
  | name == "PackageInfo_" ++ identifier = Just packageInfo
  | otherwise = Nothing
  where
    identifier = map (\character -> if character == '-' then '_' else character) (prettyShow (packageName description))
    header exports =
      [ "{-# LANGUAGE NoRebindableSyntax #-}"
      , "{-# LANGUAGE Haskell2010 #-}"
      , "{-# OPTIONS_GHC -w #-}"
      , "module " ++ name ++ " (" ++ intercalate ", " exports ++ ") where"
      , ""
      ]
    version = "Version " ++ show (versionNumbers (packageVersion description)) ++ " []"
    directories = ["Bin", "Lib", "DynLib", "Libexec", "Sysconf"]
    getter directory = "get" ++ directory ++ "Dir"

    paths =
      unlines $
        header (["version", "getDataDir", "getDataFileName"] ++ map getter directories)
          ++ [ "import qualified Control.Exception as Exception"
             , "import Data.Version (Version (..))"
             , "import Prelude"
             , "import System.Environment (getEnv)"
             , ""
             , "version :: Version"
             , "version = " ++ version
             , ""
             , "directory :: String -> IO FilePath -> IO FilePath"
             , "directory variable fallback ="
             , "  Exception.catch (getEnv (" ++ show (identifier ++ "_") ++ " ++ variable)) (\\e -> const fallback (e :: Exception.IOException))"
             , ""
             , "getDataDir :: IO FilePath"
             , "getDataDir = directory \"datadir\" (return " ++ show dataDirMarker ++ ")"
             , ""
             , "getDataFileName :: FilePath -> IO FilePath"
             , "getDataFileName name = fmap (++ \"/\" ++ name) getDataDir"
             ]
          ++ concat
            [ [ ""
              , getter directory ++ " :: IO FilePath"
              , getter directory ++ " = directory " ++ show (variableOf directory)
                  ++ " (ioError (userError " ++ show (name ++ "." ++ getter directory ++ ": Penance does not install this directory") ++ "))"
              ]
            | directory <- directories
            ]
    variableOf directory = case directory of
      "Bin" -> "bindir"
      "Lib" -> "libdir"
      "DynLib" -> "dynlibdir"
      "Libexec" -> "libexecdir"
      _ -> "sysconfdir"

    packageInfo =
      unlines $
        header ["name", "version", "synopsis", "copyright", "homepage"]
          ++ [ "import Data.Version (Version (..))"
             , "import Prelude"
             , ""
             , "name, synopsis, copyright, homepage :: String"
             , "name = " ++ show identifier
             , "synopsis = " ++ show (fromShortText (synopsis description))
             , "copyright = " ++ show (fromShortText (copyright description))
             , "homepage = " ++ show (fromShortText (homepage description))
             , ""
             , "version :: Version"
             , "version = " ++ version
             ]
