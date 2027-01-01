module Penance.Repent.Project
  ( readProject
  , readProjectPackages
  , matchGlob
  )
where

import Control.Monad (forM)
import qualified Data.ByteString as BS
import Data.List (sort, sortOn)
import qualified Data.Map.Strict as Map
import Distribution.PackageDescription (PackageDescription (..), pkgName)
import Distribution.Pretty (prettyShow)
import Penance.CabalProject (CabalProject (..), parseCabalProject)
import Penance.Component (PackageLock (..), componentsFromDescription, configurePackage)
import Penance.Error (throwCabalParseError, throwPlanError)
import Penance.List (sortNub)
import Penance.ResolvedPlan (ResolvedPlan (..), renderFlagAssignment)
import Penance.Types (CompilerId)
import Penance.Utf8.IO (readUtf8File)
import System.Directory
  ( doesDirectoryExist
  , doesFileExist
  , listDirectory
  )
import System.FilePath
  ( (</>)
  , normalise
  , splitDirectories
  , takeDirectory
  , takeExtension
  , takeFileName
  )

readProjectPackages :: CompilerId -> ResolvedPlan -> FilePath -> CabalProject -> IO [PackageLock ()]
readProjectPackages compiler plan projectRoot project = do
  required <- concat <$> traverse (expandProjectPackage projectRoot False) (defaultPackages project)
  optional <- concat <$> traverse (expandProjectPackage projectRoot True) (projectOptionalPackages project)
  locks <- forM (sortNub (required ++ optional)) $ \packagePath -> do
    cabalFile <- findCabalFile projectRoot packagePath
    cabalBytes <- BS.readFile cabalFile
    let failure message = throwPlanError ("repent: " ++ cabalFile ++ ": " ++ message)
        flagsOf name = maybe [] renderFlagAssignment (Map.lookup name (resolvedLocalFlags plan))
        configure = configurePackage compiler (resolvedPlatform plan)
    -- Flags are keyed by package name, which only the parsed file provides.
    unflagged <- either failure pure (configure [] cabalBytes)
    configured <- either failure pure (configure (flagsOf (pkgName (package unflagged))) cabalBytes)
    pure
      PackageLock
        { lockPackagePath = packagePath
        , lockCabalFile = makeRelativeProject packagePath cabalFile
        , lockDescription = configured
        , lockComponents = componentsFromDescription configured
        }
  pure (sortOn (prettyShow . pkgName . package . lockDescription) locks)

readProject :: FilePath -> IO CabalProject
readProject projectRoot = do
  contents <- readUtf8File (projectRoot </> "cabal.project")
  either (throwCabalParseError . ("repent: " ++)) pure (parseCabalProject contents)

defaultPackages :: CabalProject -> [FilePath]
defaultPackages project =
  case projectPackages project of
    [] -> ["."]
    packages -> packages

expandProjectPackage :: FilePath -> Bool -> FilePath -> IO [FilePath]
expandProjectPackage projectRoot optional patternText = do
  matches <- expandPattern projectRoot (splitDirectories (normalise patternText))
  let packagePaths = sortNub (map packagePath matches)
  if null packagePaths && not optional
    then throwPlanError ("repent: cabal.project package pattern matched nothing: " ++ patternText)
    else pure packagePaths
  where
    packagePath path
      | takeExtension path == ".cabal" = normalizeRelative (takeDirectory path)
      | otherwise = normalizeRelative path

expandPattern :: FilePath -> [FilePath] -> IO [FilePath]
expandPattern projectRoot = go projectRoot ""
  where
    go _ relative [] = pure [normalizeRelative relative]
    go directory relative (segment : remaining)
      | segment == "." = go directory relative remaining
      | segment == "**" = do
          here <- go directory relative remaining
          entries <- sortedDirectoryEntries directory
          below <- fmap concat . forM entries $ \entry -> do
            let absolute = directory </> entry
                child = appendRelative relative entry
            isDirectory <- doesDirectoryExist absolute
            if isDirectory then go absolute child (segment : remaining) else pure []
          pure (here ++ below)
      | hasGlob segment = do
          entries <- sortedDirectoryEntries directory
          fmap concat . forM (filter (matchGlob segment) entries) $ \entry ->
            descend directory relative entry remaining
      | otherwise = descend directory relative segment remaining

    descend directory relative entry remaining = do
      let absolute = directory </> entry
          child = appendRelative relative entry
      existsFile <- doesFileExist absolute
      existsDirectory <- doesDirectoryExist absolute
      case remaining of
        [] | existsFile || existsDirectory -> pure [child]
        _ | existsDirectory -> go absolute child remaining
        _ -> pure []

sortedDirectoryEntries :: FilePath -> IO [FilePath]
sortedDirectoryEntries directory = do
  exists <- doesDirectoryExist directory
  if exists then sort <$> listDirectory directory else pure []

appendRelative :: FilePath -> FilePath -> FilePath
appendRelative "" entry = entry
appendRelative relative entry = relative </> entry

normalizeRelative :: FilePath -> FilePath
normalizeRelative value =
  case normalise value of
    "" -> "."
    normalized -> normalized

hasGlob :: String -> Bool
hasGlob = any (`elem` ("*?" :: String))

matchGlob :: String -> String -> Bool
matchGlob patternText value =
  case patternText of
    [] -> null value
    '*' : patternRest ->
      matchGlob patternRest value
        || case value of
          _ : valueRest -> matchGlob patternText valueRest
          [] -> False
    '?' : patternRest ->
      case value of
        _ : valueRest -> matchGlob patternRest valueRest
        [] -> False
    patternChar : patternRest ->
      case value of
        valueChar : valueRest -> patternChar == valueChar && matchGlob patternRest valueRest
        [] -> False

findCabalFile :: FilePath -> FilePath -> IO FilePath
findCabalFile projectRoot packagePath = do
  let dir = if packagePath == "." then projectRoot else projectRoot </> packagePath
  entries <- listDirectory dir
  let cabalFiles = sort [entry | entry <- entries, takeExtension entry == ".cabal"]
  case cabalFiles of
    [name] -> pure (dir </> name)
    [] -> throwPlanError ("repent: no .cabal file found in " ++ dir)
    _ -> throwPlanError ("repent: multiple .cabal files found in " ++ dir)

makeRelativeProject :: FilePath -> FilePath -> FilePath
makeRelativeProject packagePath cabalFile =
  if packagePath == "."
    then takeFileName cabalFile
    else packagePath </> takeFileName cabalFile
