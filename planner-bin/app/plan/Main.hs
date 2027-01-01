-- | What module mode runs inside a build; see `nix/module-builder.nix`.
module Main (main) where

import Control.Exception (handle)
import Penance.Dyndrv (emitModules)
import Penance.Error (renderPenanceError)
import System.Environment (getArgs)
import System.Exit (die)

main :: IO ()
main = handle (die . renderPenanceError) $ do
  args <- getArgs
  case args of
    ["emit-modules", "--settings", settings, "--work", work, "--out", out] -> emitModules settings work out
    _ -> die "usage: penance-plan emit-modules --settings FILE --work DIR --out FILE"
