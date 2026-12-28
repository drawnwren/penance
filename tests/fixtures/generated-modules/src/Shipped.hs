module Shipped (shipped) where

import Data.Version (showVersion)
import qualified PackageInfo_generated_modules as Package
import Paths_generated_modules (getDataFileName, version)

-- | Read while running.
shipped :: IO String
shipped = do
  text <- getDataFileName "data/greeting.txt" >>= readFile
  pure (Package.name ++ " " ++ showVersion version ++ ": " ++ concat (lines text))
