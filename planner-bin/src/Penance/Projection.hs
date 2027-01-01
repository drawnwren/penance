-- | A copy of a project's package descriptions without Backpack.
--
-- HLS and @cabal repl --enable-multi-repl@ cannot load indefinite libraries, and
-- multi-repl does not support @mixins@ between packages it loads. The projection
-- makes every component a package of its own, and an indefinite library one
-- package per instantiation. They compile the project's own source files. A
-- filled signature, and a module that @mixins@ renames, becomes a generated
-- module that re-exports the real one.
--
-- Two instantiations expose modules of the same name, and HLS does not find
-- package-qualified imports of a library that it has open. So a library exposes
-- a module that others re-export under a second, unique name.
module Penance.Projection
  ( Projection (..)
  , projectionFiles
  , projectionDirectory
  , marker
  )
where

import Control.Monad (forM)
import qualified Data.ByteString as BS
import Data.List (find, intercalate, nubBy, sortOn)
import qualified Data.Map.Strict as Map
import Data.Maybe (isJust)
import Distribution.PackageDescription
import Distribution.PackageDescription.PrettyPrint (showPackageDescription)
import Distribution.Parsec (Parsec, simpleParsec)
import Distribution.Pretty (prettyShow)
import Distribution.Types.Component (Component (..), componentName)
import Distribution.Utils.Path (unsafeMakeSymbolicPath)
import Distribution.Version (anyVersion)
import Penance.Autogen (cabalModules, dataDirMarker)
import Penance.Backpack
import Penance.CabalLex (withoutFields)
import Penance.Component (LockComponent (..), PackageLock (..), Scan (..), componentLabel, componentSourceDirs, libraryLabel, moduleBase)
import Penance.Json (Json)
import Penance.List (replace, sortNub, splitOn)
import Penance.ProjectLowerer (LoadedProject (..), loadProject)
import Penance.ResolvedPlan (LocalComponentUnit (..), ResolvedPlan (..), renderUnitId)
import Penance.Utf8 (decodeUtf8)
import System.FilePath (normalise, (</>))

data Projection = Projection
  { projectionContents :: [(FilePath, String)]
  , -- | Indefinite libraries that nothing in the project instantiates.
    projectionMissing :: [String]
  }

type ComponentKey = (String, String)

data Projected = Projected
  { projectedName :: String
  , projectedCabal :: String
  , projectedModules :: [(FilePath, String)]
  , -- | What HLS calls the component, and the paths it is responsible for.
    projectedTarget :: String
  , projectedPaths :: [FilePath]
  , -- | Modules of other projected packages that this one re-exports.
    projectedUses :: [(String, String)]
  }

-- | A module, under a new name.
data Reexport = Reexport
  { reexportName :: String
  , reexportSource :: Source
  , reexportOriginal :: String
  }

data Source = OwnModule | ProjectedPackage String | ExternalPackage String

projectionDirectory :: FilePath
projectionDirectory = "dist-penance/projection"

-- | The files of the projection, with paths below the project root.
projectionFiles :: Monad m => (FilePath -> m (Maybe BS.ByteString)) -> Json -> m (Either String Projection)
projectionFiles readSource lock = do
  loaded <- loadProject readSource lock
  projectFile <- readSource "cabal.project"
  pure $ do
    project <- loaded
    settings <- maybe (Right "") (decodeUtf8) projectFile
    projectionOf project settings

projectionOf :: LoadedProject -> String -> Either String Projection
projectionOf project settings = do
  let packages = loadedPackages project
      linksOf = componentLinks (loadedPlan project) (loadedLibraries project) packages
      components =
        [ ((prettyShow (packageName (lockDescription packageLock)), componentLabel component), (packageLock, component))
        | packageLock <- packages
        , component <- lockComponents packageLock
        ]
  links <- forM components $ \(key, _) -> (,) key <$> linksOf key
  let units =
        nubBy (\left right -> instantiationUnitId left == instantiationUnitId right) $
          concatMap (concatMap closedUnits . linkInstantiations . snd) links
      definite = [key | (key, link) <- links, null (linkHoles link)]
      instantiated = [(instantiationPackage unit, instantiationComponent unit) | unit <- units]
      projectAll aliased = do
        ordinary <- forM definite $ \key -> do
          link <- linksOf key
          projected project aliased key (Map.fromList components Map.! key) (componentPackage key) (linkInstantiations link) (linkRenames link) []
        instances <- forM units $ \unit -> do
          let key = (instantiationPackage unit, instantiationComponent unit)
          link <- linksOf key
          projected project aliased key (Map.fromList components Map.! key) (instancePackage unit) (instantiationIncludes unit) (linkRenames link) (instantiationHoles unit)
        pure (ordinary ++ instances)
  -- The first pass finds out which modules need a second name.
  uses <- concatMap projectedUses <$> projectAll []
  everything <- projectAll (sortNub uses)
  pure
    Projection
      { projectionContents =
          ("cabal.project.projection", projectText settings)
            : ("hie.yaml", hieText everything)
            : concat
              [ (directory </> projectedName item ++ ".cabal", projectedCabal item)
                  : [(directory </> "gen" </> path, text) | (path, text) <- projectedModules item]
              | item <- everything
              , let directory = projectionDirectory </> projectedName item
              ]
      , projectionMissing =
          [fst key ++ ":" ++ snd key | (key, link) <- links, not (null (linkHoles link)), key `notElem` instantiated]
      }
  where
    packageName = pkgName . package

-- | An instantiation and those it needs, if no hole is left in it.
closedUnits :: Instantiation -> [Instantiation]
closedUnits unit
  | isJust (instantiationUnitId unit) =
      unit : concatMap closedUnits (instantiationIncludes unit ++ [filler | (_, InstanceModule filler _) <- instantiationHoles unit])
  | otherwise = []

componentPackage :: ComponentKey -> String
componentPackage (owner, component) = intercalate "-" (owner : splitOn ':' component)

-- | Eight characters of Cabal's hash tell the instantiations apart.
instancePackage :: Instantiation -> String
instancePackage unit =
  componentPackage (instantiationPackage unit, instantiationComponent unit)
    ++ "-" ++ take 8 (drop 1 (dropWhile (/= '+') (concat (instantiationUnitId unit))))

projected :: LoadedProject -> [(String, String)] -> ComponentKey -> (PackageLock Scan, LockComponent Scan) -> String -> [Instantiation] -> [IncludeRename] -> [(String, Provider)] -> Either String Projected
projected project aliased key (packageLock, component) name includes renames holes = do
  fillers <- traverse filler holes
  let reexports =
        nubBy (\left right -> reexportName left == reexportName right) $
          fillers
            ++ [ Reexport exposed (ProjectedPackage target) source
               | rename <- renames
               , VisibleAs pairs <- [renameModules rename]
               , Just target <- [Map.lookup (renameUnitId rename) localUnits]
               , (source, exposed) <- pairs
               , source /= exposed
               ]
            ++ [ Reexport exposed (ProjectedPackage (instancePackage include)) source
               | include <- includes
               , Just pairs <- [instantiationModules include]
               , (source, exposed) <- pairs
               , source /= exposed
               ]
      aliases = [Reexport (aliasOf name original') OwnModule original' | (owner, original') <- aliased, owner == name]
      modules = reexports ++ aliases
      dependencyNames =
        sortNub (definiteDependencies ++ map instancePackage includes ++ [name' | reexport <- reexports, name' <- sourcePackage (reexportSource reexport)])
  dependencies <- traverse dependencyOn (filter (`notElem` externalNames) dependencyNames)
  generated <- traverse (parsed . reexportName) reexports
  exposedAliases <- traverse (parsed . reexportName) aliases
  cabalModules <- traverse (parsed . fst) written
  identifier <- parsed name
  let info =
        original
          { targetBuildDepends = externalDependencies ++ dependencies
          , mixins = [mixin | mixin <- mixins original, prettyShow (mixinPackageName mixin) `notElem` localPackages]
          , buildToolDepends = [tool | tool@(ExeDependency owner _ _) <- buildToolDepends original, prettyShow owner `notElem` localPackages]
          , hsSourceDirs = map unsafeMakeSymbolicPath (["gen" | not (null modules && null written)] ++ map relocate (componentSourceDirs original))
          , otherModules = filter (`notElem` cabalModules) (otherModules original) ++ generated ++ cabalModules
          , autogenModules = filter (`notElem` cabalModules) (autogenModules original)
          , cSources = map relocate (cSources original)
          , cxxSources = map relocate (cxxSources original)
          , asmSources = map relocate (asmSources original)
          , cmmSources = map relocate (cmmSources original)
          , jsSources = map relocate (jsSources original)
          , includeDirs = map relocate (includeDirs original)
          , extraLibDirs = map relocate (extraLibDirs original)
          }
  description <- only identifier exposedAliases info
  pure
    Projected
      { projectedName = name
      , projectedCabal = showPackageDescription description
      , projectedModules = [(moduleBase (reexportName reexport) ++ ".hs", reexportText reexport) | reexport <- modules]
          ++ [(moduleBase module' ++ ".hs", text) | (module', text) <- written]
      , projectedUses = [(target, reexportOriginal reexport) | reexport <- reexports, ProjectedPackage target <- [reexportSource reexport]]
      , projectedTarget = case splitOn ':' (snd key) of
          [kind, target] | kind /= "lib" -> name ++ ":" ++ kind ++ ":" ++ target
          _ -> "lib:" ++ name
      , projectedPaths =
          [ below (directory </> path)
          | Just path <- [lockComponentMain component]
          , directory <- componentSourceDirs original
          ]
            ++ map below (componentSourceDirs original)
            ++ [projectionDirectory </> name </> "gen" | not (null modules && null written)]
      }
  where
    original = lockComponentBuildInfo component
    -- Cabal would name these after the projected package.
    written =
      [ (module', replace dataDirMarker (below (dataDir configured)) text)
      | (module', text) <- fst (cabalModules configured (scanMissing (lockComponentScan component)))
      ]
    configured = lockDescription packageLock
    packages = loadedPackages project
    localPackages = map (prettyShow . pkgName . package . lockDescription) packages
    localUnits =
      Map.fromList
        [ (renderUnitId (localUnitId unit), componentPackage (prettyShow (localUnitPackageName unit), localUnitComponent unit))
        | unit <- resolvedLocalComponents (loadedPlan project)
        ]
    below path = case normalise (lockPackagePath packageLock </> path) of
      '.' : '/' : rest -> rest
      other -> other
    -- From dist-penance/projection/NAME.
    relocate path = "../../.." </> below path

    filler (hole, provider) =
      case provider of
        UnitModule {providerLibrary = LocalProvider {providerPackage = owner, providerComponent = provided}, providerModule = module'} ->
          pure (Reexport hole (ProjectedPackage (componentPackage (owner, provided))) module')
        UnitModule {providerUnitId = unit, providerModule = module'} ->
          case [prettyShow (externalLibraryPackage library') | library' <- loadedLibraries project, externalLibraryUnitId library' == unit] of
            owner : _ -> pure (Reexport hole (ExternalPackage owner) module')
            [] -> Left ("projection: unknown unit `" ++ unit ++ "`")
        InstanceModule unit module' -> pure (Reexport hole (ProjectedPackage (instancePackage unit)) module')
        Hole _ -> Left ("projection: signature `" ++ hole ++ "` of `" ++ name ++ "` is not filled")

    externalDependencies =
      [dependency | dependency@(Dependency owner _ _) <- targetBuildDepends original, prettyShow owner `notElem` localPackages]
    externalNames = [prettyShow owner | Dependency owner _ _ <- externalDependencies]
    included = [(instantiationPackage include, instantiationComponent include) | include <- includes]
    definiteDependencies =
      [ componentPackage dependency
      | Dependency owner _ libraries <- targetBuildDepends original
      , prettyShow owner `elem` localPackages
      , libraryName' <- foldr (:) [] libraries
      , let dependency = (prettyShow owner, libraryLabel libraryName')
      , dependency `notElem` included
      ]
    dependencyOn dependency = (\owner -> Dependency owner anyVersion mainLibSet) <$> parsed dependency

    only identifier exposedAliases info =
      let base =
            emptyPackageDescription
              { specVersion = specVersion configured
              , package = PackageIdentifier identifier (pkgVersion (package configured))
              , buildTypeRaw = Just Simple
              , licenseRaw = licenseRaw configured
              }
          asMain library' = base {library = Just library' {libName = LMainLibName, libExposed = True, libVisibility = LibraryVisibilityPublic, signatures = [], exposedModules = exposedModules library' ++ exposedAliases, libBuildInfo = info}}
       in case find ((== snd key) . prettyShow . componentName) (pkgComponents configured) of
            Nothing -> Left ("projection: no component `" ++ snd key ++ "`")
            Just (CLib library') -> Right (asMain library')
            Just (CFLib flib) -> Right base {foreignLibs = [flib {foreignLibBuildInfo = info}]}
            Just (CExe executable) -> Right base {executables = [executable {buildInfo = info}]}
            Just (CTest suite) -> Right base {testSuites = [suite {testBuildInfo = info}]}
            Just (CBench bench) -> Right base {benchmarks = [bench {benchmarkBuildInfo = info}]}

parsed :: Parsec value => String -> Either String value
parsed value = maybe (Left ("projection: invalid name `" ++ value ++ "`")) Right (simpleParsec value)

reexportText :: Reexport -> String
reexportText reexport =
  unlines
    [ "{-# LANGUAGE PackageImports #-}"
    , "{-# OPTIONS_GHC -w #-}"
    , "-- Written by `repent projection`."
    , "module " ++ reexportName reexport ++ " (module " ++ imported ++ ") where"
    , ""
    , "import " ++ qualifier ++ imported
    ]
  where
    (qualifier, imported) = case reexportSource reexport of
      OwnModule -> ("", reexportOriginal reexport)
      ProjectedPackage owner -> ("", aliasOf owner (reexportOriginal reexport))
      -- The signature may have the module's own name.
      ExternalPackage owner -> (show owner ++ " ", reexportOriginal reexport)

sourcePackage :: Source -> [String]
sourcePackage OwnModule = []
sourcePackage (ProjectedPackage owner) = [owner]
sourcePackage (ExternalPackage owner) = [owner]

-- | The unique name of a module of a projected package.
aliasOf :: String -> String -> String
aliasOf owner original = "Projected.P_" ++ map underscore owner ++ "." ++ original
  where
    underscore character = if character == '-' then '_' else character

-- | The project's own settings, but for the packages it lists.
projectText :: String -> String
projectText settings =
  unlines ["-- " ++ marker, "packages: " ++ projectionDirectory ++ "/*/*.cabal", ""]
    ++ withoutFields ["packages", "optional-packages"] settings

-- | HLS uses one component for each file. The first to claim a path gets it.
hieText :: [Projected] -> String
hieText items =
  unlines $
    [ "# " ++ marker
    , "cradle:"
    , "  cabal:"
    , "    cabalProject: cabal.project.projection"
    , "    components:"
    ]
      ++ concat
        [ ["      - path: " ++ show path, "        component: " ++ show target]
        | (path, target) <- sortOn fst (nubBy (\left right -> fst left == fst right) [(path, projectedTarget item) | item <- items, path <- projectedPaths item])
        ]

-- | The first line of the files outside `projectionDirectory`, after the comment sign.
marker :: String
marker = "Written by `repent projection`; run it again after changing a .cabal file."
