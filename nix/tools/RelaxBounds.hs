-- | Apply the bound relaxations recorded in a lock to one unpacked package.
--
-- usage: relax-bounds UNIT FILE.cabal (DEPENDENCY RANGE)...
module Main (main) where

import qualified Data.ByteString as BS
import Distribution.Fields.ParseResult (runParseResult)
import Distribution.PackageDescription (GenericPackageDescription (..), PackageDescription (..))
import Distribution.PackageDescription.Parsec (parseGenericPackageDescription)
import Distribution.PackageDescription.PrettyPrint (writeGenericPackageDescription)
import Distribution.Parsec (simpleParsec)
import Penance.BoundRelaxation (relaxBounds)
import System.Environment (getArgs)
import System.Exit (die)

main :: IO ()
main = do
  arguments <- getArgs
  case arguments of
    unit : path : pairs@(_ : _) -> do
      let failure message = die ("penance: cannot relax bounds of " ++ unit ++ ": " ++ message)
      expected <- maybe (failure "malformed arguments") pure (parsePairs pairs)
      relaxed <- parse path >>= either failure pure . relaxBounds [(name, [range | (other, range) <- expected, other == name]) | (name, _) <- expected]
      writeGenericPackageDescription path relaxed
      written <- parse path
      -- Printing must not change anything a build depends on.
      if buildView written == buildView relaxed
        then putStrLn ("penance: relaxed upper bounds of " ++ unit ++ ": " ++ unwords pairs)
        else failure "the rewritten .cabal file does not mean the same as the original"
    _ -> die "usage: relax-bounds UNIT FILE.cabal (DEPENDENCY RANGE)..."
  where
    parsePairs (name : range : rest) = (:) <$> ((,) <$> simpleParsec name <*> simpleParsec range) <*> parsePairs rest
    parsePairs [] = Just []
    parsePairs [_] = Nothing
    buildView description =
      ( (genPackageFlags description, condLibrary description, condSubLibraries description)
      , (condForeignLibs description, condExecutables description)
      , (setupBuildInfo (packageDescription description), package (packageDescription description))
      )

parse :: FilePath -> IO GenericPackageDescription
parse path = do
  contents <- BS.readFile path
  case runParseResult (parseGenericPackageDescription contents) of
    (_warnings, Right description) -> pure description
    (_warnings, Left err) -> die ("penance: cannot parse " ++ path ++ ": " ++ show err)
