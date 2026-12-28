{-# LANGUAGE CPP #-}

-- | Write what a configured package's setup script decided, as GHC response
-- files. Compiled against the script's own Cabal, whose format `setup-config` has.
--
-- usage: setup-info DIST OUTPUT [FILE.buildinfo]
module Main (main) where

import Distribution.PackageDescription
import Distribution.Pretty (prettyShow)
import Distribution.Simple.Compiler (CompilerFlavor (GHC))
import Distribution.Simple.Configure (getPersistBuildConfig)
import Distribution.Simple.LocalBuildInfo (LocalBuildInfo (localPkgDescr))
#if MIN_VERSION_Cabal(3,8,0)
import Distribution.Simple.PackageDescription (readHookedBuildInfo)
#else
import Distribution.PackageDescription.Parsec (readHookedBuildInfo)
#endif
#if MIN_VERSION_Cabal(3,14,0)
import Distribution.Utils.Path (getSymbolicPath, makeSymbolicPath)
#endif
import Distribution.Verbosity (normal)
import System.Environment (getArgs)
import System.FilePath ((</>))

main :: IO ()
main = do
  dist : output : buildInfoFile <- getArgs
#if MIN_VERSION_Cabal(3,14,0)
  configured <- localPkgDescr <$> getPersistBuildConfig Nothing (makeSymbolicPath dist)
  hooked <- traverse (readHookedBuildInfo normal Nothing . makeSymbolicPath) buildInfoFile
#else
  configured <- localPkgDescr <$> getPersistBuildConfig dist
  hooked <- traverse (readHookedBuildInfo normal) buildInfoFile
#endif
  let description = foldr updatePackageDescription configured hooked
  mapM_ (write output) $
    [("lib", libBuildInfo lib) | Just lib <- [library description]]
      ++ [("lib-" ++ prettyShow name, libBuildInfo lib) | lib <- subLibraries description, LSubLibName name <- [libName lib]]
      ++ [("exe-" ++ prettyShow (exeName exe), buildInfo exe) | exe <- executables description]
      ++ [("test-" ++ prettyShow (testName test), testBuildInfo test) | test <- testSuites description]
      ++ [("bench-" ++ prettyShow (benchmarkName bench), benchmarkBuildInfo bench) | bench <- benchmarks description]

write :: FilePath -> (String, BuildInfo) -> IO ()
write output (component, info) = do
  let file extension = writeFile (output </> component ++ "." ++ extension) . unlines
      includes = map path (includeDirs info)
      libraryDirs = map path (extraLibDirs info)
  file "ghc" . map quote $
    map ("-I" ++) includes
      ++ map (("-X" ++) . prettyShow) (defaultExtensions info)
      ++ cppOptions info
      ++ map ("-optc" ++) (ccOptions info)
      ++ hcOptions GHC info
  file "cc" . map quote $ map ("-optc-I" ++) includes ++ map ("-optc" ++) (ccOptions info)
  file "ld" . map quote $
    map ("-L" ++) libraryDirs ++ map ("-l" ++) (extraLibs info) ++ map ("-optl" ++) (ldOptions info)
  file "c-sources" (map path (cSources info))
  file "extra-libraries" (extraLibs info)
  file "library-dirs" libraryDirs
  file "ld-options" (ldOptions info)
  where
#if MIN_VERSION_Cabal(3,14,0)
    path = getSymbolicPath
#else
    path = id
#endif
    quote argument = "\"" ++ concatMap escape argument ++ "\""
    escape character
      | character `elem` "\\\"" = ['\\', character]
      | otherwise = [character]
