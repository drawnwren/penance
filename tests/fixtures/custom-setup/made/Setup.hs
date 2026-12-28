{-# LANGUAGE CPP #-}

module Main (main) where

import Distribution.PackageDescription (BuildInfo (..), Library (..), PackageDescription (..), defaultLibName)
import Distribution.Simple
import Distribution.Simple.BuildPaths (autogenComponentModulesDir)
import Distribution.Simple.LocalBuildInfo (ComponentName (..), LocalBuildInfo (..))
import Distribution.Simple.PreProcess
import Distribution.Simple.Utils (rewriteFileEx)
import Distribution.Types.LocalBuildInfo (componentNameCLBIs)
import Distribution.Verbosity (normal)
#if MIN_VERSION_Cabal(3,14,0)
import Distribution.Utils.Path (interpretSymbolicPathCWD)
#endif
import System.Directory (createDirectoryIfMissing)
import System.FilePath ((</>))

-- | One module written by `configure`, one by a preprocessor during `build`,
-- and a compiler option that is only in the hook.
main :: IO ()
main =
  defaultMainWithHooks
    simpleUserHooks
      { hookedPreProcessors = [(suffix, \_ _ _ -> template)]
      , confHook = \description flags -> do
          local <- confHook simpleUserHooks description flags
          let early = autogenDirectory local
          createDirectoryIfMissing True (early </> "Made")
          rewriteFileEx normal (early </> "Made" </> "Early.hs") "module Made.Early (early) where\n\nearly :: String\nearly = \"early\"\n"
          pure local {localPkgDescr = withOption (localPkgDescr local)}
      }
  where
    autogenDirectory local =
      path (autogenComponentModulesDir local (head (componentNameCLBIs local (CLibName defaultLibName))))
#if MIN_VERSION_Cabal(3,14,0)
    path = interpretSymbolicPathCWD
#else
    path = id
#endif
#if MIN_VERSION_Cabal(3,12,0)
    suffix = Suffix "tmpl"
#else
    suffix = "tmpl"
#endif
    withOption description =
      description {library = fmap (\lib -> lib {libBuildInfo = (libBuildInfo lib) {cppOptions = ["-DFROM_HOOK=\"hook\""]}}) (library description)}
    template =
      PreProcessor
        { platformIndependent = True
        , ppOrdering = unsorted
        , runPreProcessor = mkSimplePreProcessor $ \input output _ ->
            readFile input >>= writeFile output . unlines . map expand . lines
        }
    expand "@LATE@" = "late = \"late\""
    expand line = line
