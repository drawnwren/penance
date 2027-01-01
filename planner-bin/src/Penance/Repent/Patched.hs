-- | Packages whose @.cabal@ file the project's Nix @overrides@ change. Nix
-- applies the patches and leaves the results in one directory; Cabal reads them
-- from there instead of from Hackage.
module Penance.Repent.Patched
  ( PatchedPackages
  , noPatchedPackages
  , patchedConstraints
  , patchedCabalFile
  , readPatchedPackages
  , withPatchedRepository
  , checkPatchedPackages
  )
where

import Data.List (nub)
import qualified Data.Map.Strict as Map
import Distribution.Parsec (simpleParsec)
import Distribution.Pretty (prettyShow)
import Distribution.Types.PackageName (PackageName)
import Distribution.Version (Version)
import Penance.Json (parseJson)
import Penance.Json.Decode (asArray, asObject, requiredString)
import Penance.ResolvedPlan
import Penance.Utf8.IO (readUtf8File, writeUtf8File)
import System.Directory (copyFile, createDirectory, doesFileExist, listDirectory)
import System.Environment (lookupEnv)
import System.FilePath (takeExtension, (</>))

data PatchedPackages = PatchedPackages
  { patchedDirectory :: FilePath
  , patchedEntries :: Map.Map PackageName PatchedPackage
  }
  deriving (Eq, Show)

data PatchedPackage = PatchedPackage
  { patchedVersion :: Version
  , -- | Of the archive on Hackage, which the patches apply to.
    patchedSdist :: SdistHash
  , -- | False if the patches leave the @.cabal@ file alone.
    patchedCabalChanged :: Bool
  }
  deriving (Eq, Show)

noPatchedPackages :: PatchedPackages
noPatchedPackages = PatchedPackages "" Map.empty

-- | A patch is for one version, so the solver has to stay on it.
patchedConstraints :: PatchedPackages -> [String]
patchedConstraints packages =
  [ "any." ++ prettyShow name ++ " ==" ++ prettyShow (patchedVersion entry)
  | (name, entry) <- Map.toList (patchedEntries packages)
  ]

changedEntries :: PatchedPackages -> Map.Map PackageName PatchedPackage
changedEntries = Map.filter patchedCabalChanged . patchedEntries

-- | The changed @.cabal@ file of a package such as @records-sop-0.1.1.1@.
patchedCabalFile :: PatchedPackages -> String -> Maybe FilePath
patchedCabalFile packages identifier
  | identifier `elem` [prettyShow name ++ "-" ++ prettyShow (patchedVersion entry) | (name, entry) <- Map.toList (changedEntries packages)] =
      Just (patchedDirectory packages </> "cabal" </> identifier ++ ".cabal")
  | otherwise = Nothing

readPatchedPackages :: FilePath -> IO (Either String PatchedPackages)
readPatchedPackages directory = do
  contents <- readUtf8File (directory </> "patched.json")
  pure $ do
    values <- parseJson contents >>= asArray "patched.json"
    entries <- traverse entry values
    pure (PatchedPackages directory (Map.fromList entries))
  where
    entry value = do
      fields <- asObject "patched package" value
      name <- parsed "name" fields
      version <- parsed "version" fields
      sdist <- requiredString "sdistSha256" fields
      changed <- requiredString "cabalFile" fields
      pure (name, PatchedPackage version (SdistHash sdist) (changed == "changed"))
    parsed name fields = do
      value <- requiredString name fields
      maybe (Left ("patched.json: invalid " ++ name ++ " `" ++ value ++ "`")) Right (simpleParsec value)

-- | Cabal's global options for reading the changed files. Cabal writes a cache
-- beside the archives, so it gets a copy.
withPatchedRepository :: PatchedPackages -> FilePath -> IO [String]
withPatchedRepository packages temporary
  | Map.null (changedEntries packages) = pure []
  | otherwise = do
      let repository = temporary </> "patched"
          archives = patchedDirectory packages </> "repository"
          config = temporary </> "config"
      createDirectory repository
      names <- filter ((== ".gz") . takeExtension) <$> listDirectory archives
      mapM_ (\name -> copyFile (archives </> name) (repository </> name)) names
      existing <- cabalConfig
      writeUtf8File config $
        existing ++ "\nrepository " ++ repositoryName ++ "\n  url: file+noindex://" ++ repository ++ "\n"
      pure
        [ "--config-file=" ++ config
        , "--active-repositories=:rest," ++ repositoryName ++ ":override"
        ]
  where
    repositoryName = "penance-patched"
    cabalConfig = do
      explicit <- lookupEnv "CABAL_CONFIG"
      directory <- lookupEnv "CABAL_DIR"
      case nub (maybe [] pure explicit ++ maybe [] (\path -> [path </> "config"]) directory) of
        [] -> pure ""
        path : _ -> do
          exists <- doesFileExist path
          if exists then readUtf8File path else pure ""

-- | Give patched units their Hackage archive's hash, and make sure that Cabal
-- used exactly the files it was meant to.
checkPatchedPackages :: PatchedPackages -> ResolvedPlan -> Either String ResolvedPlan
checkPatchedPackages packages plan = do
  units <- traverse check (resolvedExternalUnits plan)
  pure plan {resolvedExternalUnits = units}
  where
    check unit =
      case (Map.lookup (externalUnitName unit) (changedEntries packages), externalUnitSource unit) of
        (Just entry, HackageSdist url _)
          | externalUnitPatched unit && externalUnitVersion unit == patchedVersion entry ->
              Right unit {externalUnitSource = HackageSdist url (patchedSdist entry)}
          | otherwise -> Left ("repent: Cabal did not solve with the patched .cabal file of " ++ prettyShow (externalUnitName unit) ++ "; does cabal.project set `active-repositories`?")
        _
          | externalUnitPatched unit -> Left ("repent: " ++ prettyShow (externalUnitName unit) ++ " comes from an unknown local repository")
          | otherwise -> Right unit
