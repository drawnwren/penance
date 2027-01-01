-- | An @hie.yaml@ that gives HLS the project's compiler flags directly.
--
-- Without one HLS asks Cabal, which compiles every local package that a file
-- depends on before it answers. Here every component is a home unit of one GHC
-- session, so HLS reads all of them from source.
--
-- The flags name every module, so they are made from the .cabal files each time that
-- HLS loads the project. A list from the last solve would miss modules added since.
module Penance.Hie
  ( hieFiles
  , installedIds
  , hieText
  , hieDirectory
  , hieArgumentsFile
  , hieDependenciesFile
  , hieProgram
  , hieMarker
  )
where

import Control.Monad (forM, unless, when)
import Data.List (nub, stripPrefix)
import qualified Data.Map.Strict as Map
import qualified Distribution.Compat.NonEmptySet as NonEmptySet
import Distribution.PackageDescription
import Distribution.Pretty (prettyShow)
import GHC.ResponseFile (escapeArgs)
import Penance.Autogen (cabalModules, dataDirMarker)
import Penance.Component (LockComponent (..), PackageLock (..), Scan (..), componentFlags, componentForeignSources, componentLabel, componentSourceDirs, libraryLabel)
import qualified Penance.Json as Json
import Penance.Json.Decode (asObject, optionalString, requiredString)
import Penance.List (replace)
import Penance.ProjectLowerer (LoadedProject (..))
import Penance.ResolvedPlan (LocalComponentUnit (..), localUnit, renderUnitId)
import Penance.Splices (SourceModule (..))
import Penance.Types (ComponentKind (LibraryKind))
import System.FilePath (isAbsolute, normalise, (</>))

hieDirectory :: FilePath
hieDirectory = "dist-penance/hie"

-- | GHC's arguments, one per line.
hieArgumentsFile :: FilePath
hieArgumentsFile = hieDirectory </> "arguments"

-- | The files after whose changes HLS needs new arguments, one per line.
hieDependenciesFile :: FilePath
hieDependenciesFile = hieDirectory </> "dependencies"

-- | A link to the `repent` that `hie.yaml` runs.
hieProgram :: FilePath
hieProgram = hieDirectory </> "repent"

-- | How the first line of an @hie.yaml@ from any version starts, after the comment sign.
hieMarker :: String
hieMarker = "Written by `repent`;"

-- | HLS runs the command where this file is.
hieText :: String
hieText =
  unlines
    [ "# " ++ hieMarker ++ " pass --no-hie to keep your own."
    , "cradle:"
    , "  bios:"
    , "    shell: " ++ Json.renderJson (Json.string (hieProgram ++ " hie --project ."))
    ]

-- | The ids that libraries are installed under, by package name and version, from what
-- `ghc-pkg field "*" name,version,id` prints. For GHC, `-package` with a name and version
-- can also mean a sublibrary of that package, whose entry here has another name.
installedIds :: String -> Map.Map String String
installedIds = go . lines
  where
    go (nameLine : versionLine : idLine : rest)
      | Just name <- stripPrefix "name: " nameLine
      , Just version <- stripPrefix "version: " versionLine
      , Just identifier <- stripPrefix "id: " idLine =
          Map.insert (name ++ "-" ++ version) identifier (go rest)
    go (_ : rest) = go rest
    go [] = Map.empty

-- | The files to write, with paths below the project root, or why HLS has to ask
-- Cabal instead. Paths inside them are absolute, because GHC reads them relative
-- to wherever the editor started HLS. The map is from `installedIds`.
hieFiles :: FilePath -> Map.Map String String -> LoadedProject -> Either String [(FilePath, String)]
hieFiles root installed project = do
  externals <- Map.fromList <$> traverse external (loadedExternalUnits project)
  units <-
    forM [(packageLock, component) | packageLock <- packages, component <- lockComponents packageLock] $
      uncurry (unitFiles externals)
  let arguments = concat [["-unit", '@' : root </> path] | ((path, _), _) <- units]
      dependencies = map (normalise . (root </>)) (["cabal.project", "penance.lock"] ++ map lockCabalFile packages)
  -- The arguments last, so that they never name a file that is not there.
  pure (concatMap (uncurry (:)) units ++ [(hieDependenciesFile, unlines dependencies), (hieArgumentsFile, unlines arguments)])
  where
    packages = loadedPackages project
    nameOf = prettyShow . pkgName . package . lockDescription
    localNames = map nameOf packages
    -- GHC runs splices from bytecode, and has nothing to load C code from.
    usesSplices = any (scanRunsCode . lockComponentScan) (concatMap lockComponents packages)

    external value = do
      fields <- asObject "external unit" value
      unit <- requiredString "unitId" fields
      name <- requiredString "name" fields
      version <- requiredString "version" fields
      component <- optionalString "component" fields
      pure (unit, (name ++ "-" ++ version, maybe True (== "lib") component))

    unitFiles externals packageLock component = do
      unit <- localUnit (loadedPlan project) owner (componentLabel component)
      when (buildType configured `notElem` [Simple]) $
        Left ("`" ++ name ++ "` has a setup script")
      unless (null (lockComponentSignatures component) && null (mixins info)) $
        Left (label ++ " uses Backpack or `mixins`; `repent projection` supports those")
      unless (null (scanGenerated scan)) $
        Left (label ++ " has modules that a preprocessor makes")
      when (usesSplices && lockComponentName component `elem` libraryNames && hasNativeCode) $
        Left (label ++ " has C code or native libraries, which splices may run")
      case [provider | ExeDependency provided _ _ <- buildToolDepends info, let provider = prettyShow provided, provider `elem` localNames] of
        tool : _ -> Left (label ++ " uses the local build tool `" ++ tool ++ "`")
        [] -> pure ()
      -- A module that has no source yet is a target too. HLS finds it once it does.
      let (generated, _) = cabalModules configured (scanMissing scan)
      dependencies <- forM (localUnitExternalDepends unit) $ \dependency ->
        case Map.lookup (renderUnitId dependency) externals of
          Just (identifier, True) -> pure identifier
          _ -> Left (label ++ " uses `" ++ renderUnitId dependency ++ "`, a sublibrary")
      let directory = root </> hieDirectory </> renderUnitId (localUnitId unit)
          targets =
            nub (lockComponentModules component)
              ++ [ below (sourcePath source)
                 | Just path <- [lockComponentMain component]
                 , Just source <- [Map.lookup path (scanSources scan)]
                 ]
          flags =
            [ "-this-unit-id", renderUnitId (localUnitId unit)
            , "-this-package-name", name
            , "-working-dir", packageRoot
            , "-hide-all-packages", "-no-user-package-db", "-package-env", "-"
            , "-i"
            ]
              ++ ["-i" ++ below path | path <- componentSourceDirs info]
              ++ ["-i" ++ directory | not (null generated)]
              ++ concatMap packageFlag dependencies
              ++ concat [["-package-id", identifier] | identifier <- localDependencies]
              ++ componentFlags info
              ++ ["-I" ++ below path | path <- includeDirs info]
              ++ map ("-optP" ++) (cppOptions info)
      pure
        ( (hieDirectory </> renderUnitId (localUnitId unit) </> "flags", escapeArgs (flags ++ targets))
        , [ (hieDirectory </> renderUnitId (localUnitId unit) </> module' ++ ".hs", replace dataDirMarker (below (dataDir configured)) text)
          | (module', text) <- generated
          ]
        )
      where
        configured = lockDescription packageLock
        info = lockComponentBuildInfo component
        scan = lockComponentScan component
        owner = pkgName (package configured)
        name = prettyShow owner
        label = "`" ++ name ++ ":" ++ componentLabel component ++ "`"
        libraryNames = [lockComponentName item | item <- lockComponents packageLock, lockComponentKind item == LibraryKind]
        hasNativeCode =
          not (null (componentForeignSources info))
            || not (null (extraLibs info) && null (pkgconfigDepends info))
        packageRoot = normalise (root </> lockPackagePath packageLock)
        packageFlag identifier = maybe ["-package", identifier] (\found -> ["-package-id", found]) (Map.lookup identifier installed)
        below path = if isAbsolute path then path else normalise (packageRoot </> path)
        localDependencies =
          nub
            [ renderUnitId (localUnitId unit)
            | Dependency dependency _ libraries <- targetBuildDepends info
            , library' <- NonEmptySet.toList libraries
            , Right unit <- [localUnit (loadedPlan project) dependency (libraryLabel library')]
            ]
