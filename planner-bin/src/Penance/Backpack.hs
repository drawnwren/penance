-- | Which Backpack instantiations a component uses.
--
-- Cabal's plan.json lists every instantiated unit but not what fills its
-- holes. The assignment follows from the consumer's @mixins@, and Cabal's own
-- hash of that assignment is the unit id, so each result is checked against
-- the plan.
module Penance.Backpack
  ( ComponentLinks (..)
  , Instantiation (..)
  , Provider (..)
  , ProviderLibrary (..)
  , ExternalLibrary (..)
  , IncludeRename (..)
  , VisibleModules (..)
  , componentLinks
  )
where

import Control.Monad (unless)
import Data.List (find, nub, partition, sort, sortOn)
import qualified Data.Map.Lazy as LazyMap
import qualified Data.Map.Strict as Map
import Data.Maybe (fromMaybe)
import Distribution.Backpack (mkDefUnitId)
import Distribution.ModuleName (ModuleName)
import Distribution.PackageDescription (BuildInfo (..), PackageDescription (package), pkgName)
import Distribution.Parsec (simpleParsec)
import Distribution.Pretty (prettyShow)
import Distribution.Types.ComponentId (mkComponentId)
import Distribution.Types.Dependency (Dependency (..))
import Distribution.Types.IncludeRenaming (IncludeRenaming (..))
import Distribution.Types.LibraryName (LibraryName (..))
import Distribution.Types.Mixin (Mixin (..))
import Distribution.Types.Module (Module (..))
import Distribution.Types.ModuleRenaming (ModuleRenaming (..))
import Distribution.Types.PackageName (PackageName)
import Distribution.Types.UnitId (mkUnitId, unDefUnitId, unsafeMkDefUnitId)
import qualified Distribution.Compat.NonEmptySet as NonEmptySet
import Penance.Component (LockComponent (..), LockComponentName (..), PackageLock (..))
import Penance.ResolvedPlan (LocalComponentUnit (..), ResolvedPlan (..), renderUnitId)
import Penance.Types (ComponentKind (..))

data ComponentLinks = ComponentLinks
  { linkInstantiations :: [Instantiation]
  , linkRenames :: [IncludeRename]
  , -- | Signatures that whoever uses this library has to fill: its own, and those
    -- it leaves open in the libraries it includes.
    linkHoles :: [String]
  }

-- | An indefinite library with its holes filled, though perhaps only by holes of
-- the library that includes it.
data Instantiation = Instantiation
  { -- | Cabal's name for the unit, which it only has once no hole is left.
    instantiationUnitId :: Maybe String
  , instantiationPackage :: String
  , instantiationComponent :: String
  , instantiationHoles :: [(String, Provider)]
  , -- | The names its modules get, unless they keep their own.
    instantiationModules :: Maybe [(String, String)]
  , -- | The libraries it includes, filled the same way. Empty while it has holes.
    instantiationIncludes :: [Instantiation]
  }
  deriving (Eq, Show)

data Provider
  = -- | Left to the including library's hole of this name.
    Hole String
  | UnitModule
      { providerUnitId :: String
      , providerLibrary :: ProviderLibrary
      , providerModule :: String
      }
  | InstanceModule Instantiation String
  deriving (Eq, Show)

data ProviderLibrary
  = LocalProvider {providerPackage :: String, providerComponent :: String}
  | ExternalProvider
  deriving (Eq, Show)

isClosed :: Provider -> Bool
isClosed (Hole _) = False
isClosed UnitModule {} = True
isClosed (InstanceModule instantiation _) = all (isClosed . snd) (instantiationHoles instantiation)

-- | A library the project depends on but does not build itself.
data ExternalLibrary = ExternalLibrary
  { externalLibraryPackage :: PackageName
  , externalLibraryComponent :: String
  , externalLibraryUnitId :: String
  }

-- | The modules a @mixins@ entry exposes from a dependency.
data IncludeRename = IncludeRename
  { renameUnitId :: String
  , renameModules :: VisibleModules
  }

data VisibleModules
  = -- | Only these, as (module, name).
    VisibleAs [(String, String)]
  | -- | All but these. Only external libraries need it: the plan does not say
    -- which modules they have.
    VisibleExcept [String]
  deriving (Eq, Show)

data LocalLibrary = LocalLibrary
  { libraryPackage :: PackageName
  , libraryComponent :: LockComponent
  , libraryUnitId :: String
  , libraryMixins :: [IncludeRenaming]
  , libraryHoles :: [String]
  }

-- | A package and one of its components.
type ComponentKey = (String, String)

-- | One use of an indefinite library, before it is known what fills its holes.
data Include = Include
  { includeLibrary :: LocalLibrary
  , includeRequires :: [(String, String)]
  , includeModules :: Maybe [(String, String)]
  }

data Candidate = Ready Provider | Included Int String

-- | Links of every component of the project. Apply it to the project once: the
-- components share the work.
componentLinks :: ResolvedPlan -> [ExternalLibrary] -> [PackageLock] -> ComponentKey -> Either String ComponentLinks
componentLinks plan externals packages = linksOf
  where
    linksOf key = fromMaybe (Left ("Backpack: unknown component `" ++ showKey key ++ "`")) (Map.lookup key table)
    -- Lazy, because entries refer to those of the libraries they include.
    table =
      LazyMap.fromList
        [ ((prettyShow owner, renderLockComponentName (lockComponentName component)), linkComponent plan (directExternals owner component) packages linksOf component)
        | packageLock <- packages
        , let owner = pkgName (package (lockDescription packageLock))
        , component <- lockComponents packageLock
        ]
    directExternals owner component =
      [ library
      | unit <- resolvedLocalComponents plan
      , localUnitPackageName unit == owner
      , localUnitComponent unit == renderLockComponentName (lockComponentName component)
      , let direct = map renderUnitId (localUnitExternalDepends unit)
      , library <- externals
      , externalLibraryUnitId library `elem` direct
      ]

showKey :: ComponentKey -> String
showKey (owner, component) = owner ++ ":" ++ component

linkComponent :: ResolvedPlan -> [ExternalLibrary] -> [PackageLock] -> (ComponentKey -> Either String ComponentLinks) -> LockComponent -> Either String ComponentLinks
linkComponent plan externals packages linksOf component = do
  libraries <- concat <$> traverse localLibrary dependencies
  externalIncludes <- concat <$> traverse externalInclude dependencies
  let (definite, indefinite) = partition (null . libraryHoles) libraries
  renames <- (++ externalIncludes) . concat <$> traverse libraryRenames definite
  externalUnits <- concat <$> traverse externalUnit dependencies
  definiteModules <- Map.unionsWith (++) . (map externalProvides externalIncludes ++) <$> traverse libraryProvides definite
  includes <- concat <$> traverse includesOf indefinite
  let provided =
        Map.unionWith (++) (Map.map (map Ready) definiteModules) $
          Map.fromListWith (++)
            [ (exposed, [Included index original])
            | (index, include) <- zip [0 ..] includes
            , (original, exposed) <- fromMaybe (ownModules (includeLibrary include)) (includeModules include)
            ]
      unlisted = unlistedModules externalUnits externalIncludes
  instantiations <- mergeInstantiations <$> traverse (instantiate includes provided unlisted []) [0 .. length includes - 1]
  pure
    ComponentLinks
      { linkInstantiations = instantiations
      , linkRenames = renames
      , linkHoles = if isLibrary then nub (sort (lockComponentSignatures component ++ concatMap openHoles instantiations)) else []
      }
  where
    info = lockComponentBuildInfo component
    name = renderLockComponentName (lockComponentName component)
    failure message = Left ("Backpack in `" ++ name ++ "`: " ++ message)
    unsupported what = failure (what ++ " is not supported")
    isLibrary = lockComponentKind component == LibraryKind
    dependencies = nub (concatMap dependencyLibraries (targetBuildDepends info))

    mixinsOf packageName libraryName =
      [ mixinIncludeRenaming mixin
      | mixin <- mixins info
      , mixinPackageName mixin == packageName
      , mixinLibraryName mixin == libraryName
      ]

    dependencyLibraries (Dependency packageName _ names) =
      [(packageName, libraryName) | libraryName <- NonEmptySet.toList names]

    localLibrary (packageName, libraryName) =
      traverse
        ( \found -> do
            unit <- localUnit packageName (componentNameOf libraryName)
            links <- linksOf (prettyShow packageName, componentNameOf libraryName)
            pure
              LocalLibrary
                { libraryPackage = packageName
                , libraryComponent = found
                , libraryUnitId = unit
                , libraryMixins = mixinsOf packageName libraryName
                , libraryHoles = linkHoles links
                }
        )
        [ candidate
        | packageLock <- packages
        , pkgName (package (lockDescription packageLock)) == packageName
        , candidate <- lockComponents packageLock
        , renderLockComponentName (lockComponentName candidate) == componentNameOf libraryName
        ]

    localUnit packageName componentName =
      case [ renderUnitId (localUnitId unit)
           | unit <- resolvedLocalComponents plan
           , localUnitPackageName unit == packageName
           , localUnitComponent unit == componentName
           ] of
        [unit] -> Right unit
        _ -> failure ("the solver has no unique unit for `" ++ prettyShow packageName ++ ":" ++ componentName ++ "`")

    externalUnit (packageName, libraryName) =
      case [ externalLibraryUnitId library
           | library <- externals
           , externalLibraryPackage library == packageName
           , externalLibraryComponent library == componentNameOf libraryName
           ] of
        units@(_ : _ : _)
          | not (null (mixinsOf packageName libraryName)) ->
              failure ("the solver has no unique unit for `" ++ prettyShow packageName ++ "`")
          | otherwise -> pure units
        units -> pure units

    -- One entry for each `mixins` line about an external library.
    externalInclude dependency@(packageName, libraryName) = do
      units <- externalUnit dependency
      sequence
        [ IncludeRename unit <$> externalVisible renaming
        | unit <- units
        , renaming <- mixinsOf packageName libraryName
        ]

    externalVisible renaming = do
      definiteOnly renaming
      pure $ case includeProvidesRn renaming of
        DefaultRenaming -> VisibleExcept []
        HidingRenaming hidden -> VisibleExcept (map prettyShow hidden)
        ModuleRenaming pairs -> VisibleAs (renderPairs pairs)

    -- External libraries that may have a module of the given name. The plan does
    -- not list their modules; the unit id tells which one the solver chose.
    unlistedModules units entries exposed =
      [ UnitModule {providerUnitId = unit, providerLibrary = ExternalProvider, providerModule = exposed}
      | unit <- nub units
      , let own = [renameModules include | include <- entries, renameUnitId include == unit]
      , null own || or [exposed `notElem` hidden | VisibleExcept hidden <- own]
      ]

    externalProvides include =
      Map.fromListWith (++)
        [ (exposed, [UnitModule {providerUnitId = renameUnitId include, providerLibrary = ExternalProvider, providerModule = original}])
        | VisibleAs pairs <- [renameModules include]
        , (original, exposed) <- pairs
        ]

    -- Names under which a library's modules are visible, with their origin.
    visibleModules library =
      case libraryMixins library of
        [] -> pure (ownModules library)
        renamings -> nub . concat <$> traverse (\renaming -> definiteOnly renaming >> pure (visibleThrough own renaming)) renamings
      where
        own = lockComponentModules (libraryComponent library)

    ownModules library = [(m, m) | m <- lockComponentModules (libraryComponent library)]

    definiteOnly renaming =
      unless (isDefault (includeRequiresRn renaming)) $
        failure "`requires` in mixins of a library without signatures"

    visibleThrough own renaming =
      case includeProvidesRn renaming of
        DefaultRenaming -> map (\m -> (m, m)) own
        HidingRenaming hidden -> [(m, m) | m <- own, m `notElem` map prettyShow hidden]
        ModuleRenaming pairs -> renderPairs pairs

    renderPairs pairs = [(prettyShow from, prettyShow to) | (from, to) <- pairs]

    libraryRenames library
      | null (libraryMixins library) = pure []
      | otherwise = do
          visible <- visibleModules library
          pure [IncludeRename {renameUnitId = libraryUnitId library, renameModules = VisibleAs visible}]

    libraryProvides library = do
      visible <- visibleModules library
      pure $
        Map.fromListWith (++)
          [ ( exposed
            , [ UnitModule
                  { providerUnitId = libraryUnitId library
                  , providerLibrary =
                      LocalProvider
                        { providerPackage = prettyShow (libraryPackage library)
                        , providerComponent = renderLockComponentName (lockComponentName (libraryComponent library))
                        }
                  , providerModule = original
                  }
              ]
            )
          | (original, exposed) <- visible
          ]

    -- Each `mixins` entry includes the library once more, with its own holes.
    includesOf library =
      case libraryMixins library of
        [] -> pure [Include {includeLibrary = library, includeRequires = [], includeModules = Nothing}]
        renamings -> traverse (includeThrough library) renamings

    includeThrough library renaming = do
      requirements <-
        case includeRequiresRn renaming of
          DefaultRenaming -> pure []
          HidingRenaming _ -> unsupported "`requires hiding` in mixins"
          ModuleRenaming pairs -> pure (renderPairs pairs)
      case filter (`notElem` libraryHoles library) (map fst requirements) of
        unknown : _ -> failure ("mixins require `" ++ unknown ++ "`, which is not a signature of `" ++ prettyShow (libraryPackage library) ++ "`")
        [] -> pure ()
      pure
        Include
          { includeLibrary = library
          , includeRequires = requirements
          , includeModules =
              if isDefault (includeProvidesRn renaming)
                then Nothing
                else Just (visibleThrough (lockComponentModules (libraryComponent library)) renaming)
          }

    -- `path` holds the includes whose holes are being filled, to notice a cycle.
    instantiate includes provided unlisted path index
      | index `elem` path = unsupported "two libraries that fill each other's signatures"
      | otherwise = do
          let include = includes !! index
              library = includeLibrary include
              key = (prettyShow (libraryPackage library), renderLockComponentName (lockComponentName (libraryComponent library)))
              fill hole =
                let wanted = fromMaybe hole (lookup hole (includeRequires include))
                 in case (Map.lookup wanted provided, unlisted wanted) of
                      (Just [Ready provider], _) -> pure [provider]
                      (Just [Included other original], _) -> do
                        filler <- instantiate includes provided unlisted (index : path) other
                        pure [InstanceModule filler original]
                      (Just _, _) -> failure ("signature `" ++ wanted ++ "` has several implementations")
                      (Nothing, []) | not isLibrary -> failure ("no dependency implements signature `" ++ wanted ++ "`")
                      (Nothing, unlistedProviders) -> pure (unlistedProviders ++ [Hole wanted | isLibrary])
          candidates <- traverse fill (libraryHoles library)
          -- Each combination costs a hash during evaluation.
          let closed = filter (all (isClosed . snd)) (map (zip (libraryHoles library)) (take 10000 (sequence candidates)))
              -- Only a hash can tell that an unlisted module fills a hole, and a
              -- unit with holes has none; so those stay open.
              open = zip (libraryHoles library) (map last candidates)
          units <- traverse (\holes -> (,) holes <$> instantiatedUnit key holes) closed
          holes <-
            case (find (solvedUnit . snd) units, units) of
              (Just (found, _), _) -> pure found
              _ | not (all (isClosed . snd) open) -> pure open
              (Nothing, [(_, unit)]) -> failure ("computed unit `" ++ unit ++ "` was not solved; run `repent`")
              _ ->
                failure
                  ( "cannot tell which modules implement the signatures of `" ++ prettyShow (libraryPackage library)
                      ++ "`; name those from packages outside the project in `mixins`, or run `repent` if the lock is old"
                  )
          complete key (sortOn fst holes) (includeModules include)

    complete key holes modules
      | all (isClosed . snd) holes = do
          unit <- instantiatedUnit key holes
          unless (solvedUnit unit) $ failure ("computed unit `" ++ unit ++ "` was not solved; run `repent`")
          included <- linkInstantiations <$> linksOf key
          nested <- traverse (substitute (Map.fromList holes)) included
          pure (instantiation (Just unit) nested)
      | otherwise = pure (instantiation Nothing [])
      where
        instantiation unit nested =
          Instantiation
            { instantiationUnitId = unit
            , instantiationPackage = fst key
            , instantiationComponent = snd key
            , instantiationHoles = holes
            , instantiationModules = modules
            , instantiationIncludes = nested
            }

    substitute filled instantiation
      | null (openHoles instantiation) = pure instantiation
      | otherwise = do
          holes <- traverse (traverse (substituteProvider filled)) (instantiationHoles instantiation)
          complete (instantiationPackage instantiation, instantiationComponent instantiation) holes (instantiationModules instantiation)

    substituteProvider filled provider =
      case provider of
        Hole hole -> maybe (failure ("signature `" ++ hole ++ "` is not filled")) pure (Map.lookup hole filled)
        UnitModule {} -> pure provider
        InstanceModule instantiation original -> (`InstanceModule` original) <$> substitute filled instantiation

    solvedUnit unit = any ((== unit) . renderUnitId) (resolvedInstantiations plan)

    instantiatedUnit (owner, componentName) holes = do
      packageName <- maybe (failure ("invalid package name `" ++ owner ++ "`")) pure (simpleParsec owner)
      unit <- localUnit packageName componentName
      substitution <- Map.fromList <$> traverse holeModule holes
      pure (prettyShow (unDefUnitId (mkDefUnitId (mkComponentId unit) substitution)))

    holeModule (hole, provider) = do
      holeName <- moduleName hole
      (unit, original) <-
        case provider of
          UnitModule {providerUnitId = unit, providerModule = original} -> pure (unit, original)
          InstanceModule Instantiation {instantiationUnitId = Just unit} original -> pure (unit, original)
          _ -> failure ("signature `" ++ hole ++ "` is not filled")
      implementation <- moduleName original
      pure (holeName, Module (unsafeMkDefUnitId (mkUnitId unit)) implementation)

    moduleName :: String -> Either String ModuleName
    moduleName value = maybe (failure ("invalid module name `" ++ value ++ "`")) Right (simpleParsec value)

-- | Includes with the same implementations are one unit, seen under all names.
mergeInstantiations :: [Instantiation] -> [Instantiation]
mergeInstantiations instantiations =
  [ first {instantiationModules = nub . concat <$> traverse instantiationModules same}
  | unit <- nub (map identity instantiations)
  , same@(first : _) <- [filter ((== unit) . identity) instantiations]
  ]
  where
    identity instantiation =
      (instantiationPackage instantiation, instantiationComponent instantiation, instantiationHoles instantiation)

openHoles :: Instantiation -> [String]
openHoles = concatMap (open . snd) . instantiationHoles
  where
    open (Hole hole) = [hole]
    open UnitModule {} = []
    open (InstanceModule instantiation _) = openHoles instantiation

isDefault :: ModuleRenaming -> Bool
isDefault DefaultRenaming = True
isDefault _ = False

componentNameOf :: LibraryName -> String
componentNameOf LMainLibName = "lib"
componentNameOf (LSubLibName name) = "lib:" ++ prettyShow name
