-- | What module mode has to know about each module before it can compile it.
module Penance.ModulePlan
  ( PlannedModule (..)
  , planModules
  )
where

import qualified Data.ByteString as BS
import qualified Data.ByteString.Char8 as Char8
import Data.List (isInfixOf)
import Penance.CompileTime (extensionsOf, runsCode, sourcePragmas)
import Penance.GhcMakefile (ModuleDep (..), moduleGraphFromMakefile)
import System.FilePath ((</>))

data PlannedModule = PlannedModule
  { pmSource :: FilePath
  , -- | The sources of the modules it imports.
    pmDeps :: [FilePath]
  , -- | GHC runs code for it, and so needs the code of what it imports.
    pmRunsCode :: Bool
  , -- | It may read other files of the package.
    pmReadsFiles :: Bool
  , -- | For a `foreign export`, GHC writes a header that C code can include.
    pmWritesStubs :: Bool
  }
  deriving (Eq, Show)

-- | The modules in the output of @ghc -M@, each after those it imports. The
-- sources are in the directory @root@, and GHC compiles all with these flags.
planModules :: FilePath -> [String] -> FilePath -> IO [PlannedModule]
planModules root flags makefile = moduleGraphFromMakefile makefile >>= traverse plan
  where
    plan dep = do
      contents <- BS.readFile (root </> moduleSource dep)
      let pragmas = sourcePragmas contents
          runs = runsCode flags pragmas
      pure
        PlannedModule
          { pmSource = moduleSource dep
          , pmDeps = moduleSourceDeps dep
          , pmRunsCode = runs
          , pmReadsFiles = runs || any (`elem` ["CPP", "CApiFFI"]) (extensionsOf flags pragmas)
          , pmWritesStubs = map Char8.pack ["foreign", "export"] `isInfixOf` Char8.words contents
          }
