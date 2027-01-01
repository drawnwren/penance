-- | An @hie.yaml@ that gives HLS the project's compiler flags directly.
--
-- Without one HLS asks Cabal, which compiles every local package that a file
-- depends on before it answers. Here every component is a home unit of one GHC
-- session, so HLS reads all of them from source.
module Penance.Hie
  ( hieFiles
  , hieDirectory
  , hieMarker
  )
where

import Control.Monad (forM, unless, when)
import Data.List (nub)
import qualified Data.Map.Strict as Map
import Distribution.Compiler (CompilerFlavor (GHC))
import Distribution.PackageDescription
import Distribution.Pretty (prettyShow)
import GHC.ResponseFile (escapeArgs)
import Penance.Autogen (cabalModule, dataDirMarker)
import Penance.Component (LockComponent (..), LockComponentName (..), PackageLock (..))
import qualified Penance.Json as Json
import Penance.Json.Decode (asObject, optionalString, requiredString)
import Penance.ProjectLowerer (LoadedProject (..))
import Penance.ResolvedPlan (LocalComponentUnit (..), ResolvedPlan (..), renderUnitId)
import Penance.Splices (SourceModule (..))
import Penance.Types (ComponentKind (LibraryKind))
import System.FilePath (isAbsolute, normalise, (</>))

hieDirectory :: FilePath
hieDirectory = "dist-penance/hie"

-- | The first line of @hie.yaml@, after the comment sign.
hieMarker :: String
hieMarker = "Written by `repent`; run it again after changing a .cabal file, or pass --no-hie to keep your own."

-- | The files to write, with paths below the project root, or why HLS has to ask
-- Cabal instead. Paths inside them are absolute, because GHC reads them relative
-- to wherever the editor started HLS.
hieFiles :: FilePath -> LoadedProject -> Either String [(FilePath, String)]
hieFiles root project = do
  externals <- Map.fromList <$> traverse external (loadedExternalUnits project)
  units <-
    forM [(packageLock, component) | packageLock <- packages, component <- lockComponents packageLock] $
      uncurry (unitFiles externals)
  let responses = map fst units
  pure (("hie.yaml", hieText (map ((root </>) . fst) responses)) : concatMap (uncurry (:)) units)
  where
    packages = loadedPackages project
    nameOf = prettyShow . pkgName . package . lockDescription
    localNames = map nameOf packages
    localUnits =
      Map.fromList
        [ ((prettyShow (localUnitPackageName unit), localUnitComponent unit), unit)
        | unit <- resolvedLocalComponents (loadedPlan project)
        ]
    -- GHC runs splices from bytecode, and has nothing to load C code from.
    usesSplices = any lockComponentNeedsFullDb (concatMap lockComponents packages)

    external value = do
      fields <- asObject "external unit" value
      unit <- requiredString "unitId" fields
      name <- requiredString "name" fields
      version <- requiredString "version" fields
      component <- optionalString "component" fields
      pure (unit, (name ++ "-" ++ version, maybe True (== "lib") component))

    unitFiles externals packageLock component = do
      unit <- maybe (Left (label ++ " is not in the lock")) Right (Map.lookup (name, componentName) localUnits)
      when (buildType configured `notElem` [Simple]) $
        Left ("`" ++ name ++ "` has a setup script")
      unless (null (lockComponentSignatures component) && null (mixins info)) $
        Left (label ++ " uses Backpack or `mixins`; `repent projection` supports those")
      unless (null (lockComponentGenerated component)) $
        Left (label ++ " has modules that a preprocessor makes")
      when (usesSplices && lockComponentName component `elem` libraryNames && hasNativeCode) $
        Left (label ++ " has C code or native libraries, which splices may run")
      case [prettyShow owner | ExeDependency owner _ _ <- buildToolDepends info, prettyShow owner `elem` localNames] of
        tool : _ -> Left (label ++ " uses the local build tool `" ++ tool ++ "`")
        [] -> pure ()
      generated <- forM (lockComponentMissing component) $ \module' ->
        case cabalModule configured module' of
          Just text -> pure (module', text)
          Nothing -> Left (label ++ " has no source for `" ++ module' ++ "`")
      dependencies <- forM (localUnitExternalDepends unit) $ \dependency ->
        case Map.lookup (renderUnitId dependency) externals of
          Just (identifier, True) -> pure identifier
          _ -> Left (label ++ " uses `" ++ renderUnitId dependency ++ "`, a sublibrary")
      let directory = root </> hieDirectory </> renderUnitId (localUnitId unit)
          mainFile = lockComponentMain component
          targets =
            [module' | module' <- nub (lockComponentModules component), Just module' /= mainFile]
              ++ [ below (sourcePath source)
                 | Just path <- [mainFile]
                 , Just source <- [Map.lookup path (lockComponentSources component)]
                 ]
          flags =
            [ "-this-unit-id", renderUnitId (localUnitId unit)
            , "-this-package-name", name
            , "-working-dir", packageRoot
            , "-hide-all-packages", "-no-user-package-db", "-package-env", "-"
            , "-i"
            ]
              ++ ["-i" ++ below path | path <- sourceDirs]
              ++ ["-i" ++ directory | not (null generated)]
              ++ concat [["-package", identifier] | identifier <- dependencies]
              ++ concat [["-package-id", identifier] | identifier <- localDependencies]
              ++ [ "-X" ++ language
                 | language <- maybe "Haskell98" prettyShow (defaultLanguage info) : map prettyShow (oldExtensions info ++ defaultExtensions info)
                 ]
              ++ ["-I" ++ below path | path <- includeDirs info]
              ++ map ("-optP" ++) (cppOptions info)
              ++ hcOptions GHC info
      pure
        ( (hieDirectory </> renderUnitId (localUnitId unit) </> "flags", escapeArgs (flags ++ targets))
        , [ (hieDirectory </> renderUnitId (localUnitId unit) </> module' ++ ".hs", replaceMarker (below (dataDir configured)) text)
          | (module', text) <- generated
          ]
        )
      where
        configured = lockDescription packageLock
        info = lockComponentBuildInfo component
        name = nameOf packageLock
        componentName = renderLockComponentName (lockComponentName component)
        label = "`" ++ name ++ ":" ++ componentName ++ "`"
        libraryNames = [lockComponentName item | item <- lockComponents packageLock, lockComponentKind item == LibraryKind]
        hasNativeCode =
          not (null (cSources info) && null (cxxSources info) && null (asmSources info) && null (cmmSources info))
            || not (null (extraLibs info) && null (pkgconfigDepends info))
        packageRoot = normalise (root </> lockPackagePath packageLock)
        below path = if isAbsolute path then path else normalise (packageRoot </> path)
        sourceDirs = case map prettyShow (hsSourceDirs info) of
          [] -> ["."]
          directories -> directories
        localDependencies =
          nub
            [ renderUnitId (localUnitId unit)
            | Dependency owner _ libraries <- targetBuildDepends info
            , libraryName' <- foldr (:) [] libraries
            , let library' = case libraryName' of LMainLibName -> "lib"; LSubLibName sub -> "lib:" ++ prettyShow sub
            , Just unit <- [Map.lookup (prettyShow owner, library') localUnits]
            ]

-- | HLS starts the session again when one of the dependencies changes.
hieText :: [FilePath] -> String
hieText responses =
  unlines $
    ["# " ++ hieMarker, "cradle:", "  direct:", "    arguments:"]
      ++ concat [["      - \"-unit\"", "      - " ++ quoted ('@' : path)] | path <- responses]
      ++ ["dependencies:"]
      ++ ["  - " ++ quoted path | path <- responses]
  where
    quoted = Json.renderJson . Json.string

replaceMarker :: String -> String -> String
replaceMarker new = go
  where
    go [] = []
    go text@(character : rest)
      | take (length dataDirMarker) text == dataDirMarker = new ++ go (drop (length dataDirMarker) text)
      | otherwise = character : go rest
