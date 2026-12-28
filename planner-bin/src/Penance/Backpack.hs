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
  , IncludeRename (..)
  , componentLinks
  )
where

import Control.Monad (unless, when)
import Data.List (isPrefixOf, partition, sortOn)
import qualified Data.Map.Strict as Map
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

data ComponentLinks = ComponentLinks
  { linkInstantiations :: [Instantiation]
  , linkRenames :: [IncludeRename]
  }

-- | An indefinite library with every hole filled.
data Instantiation = Instantiation
  { instantiationUnitId :: String
  , instantiationPackage :: String
  , instantiationComponent :: String
  , instantiationHoles :: [(String, Provider)]
  }

data Provider = Provider
  { providerUnitId :: String
  , providerPackage :: String
  , providerComponent :: String
  , providerModule :: String
  }

-- | The modules a @mixins@ entry exposes from a dependency, as (module, name).
data IncludeRename = IncludeRename
  { renameUnitId :: String
  , renameModules :: [(String, String)]
  }

data LocalLibrary = LocalLibrary
  { libraryPackage :: PackageName
  , libraryComponent :: LockComponent
  , libraryUnitId :: String
  , libraryMixins :: [IncludeRenaming]
  }

componentLinks :: ResolvedPlan -> [PackageLock] -> LockComponent -> Either String ComponentLinks
componentLinks plan packages component = do
  libraries <- traverse localLibrary [found | dependency <- targetBuildDepends info, found <- dependencyLibraries dependency]
  let (indefinite, definite) = partition (not . null . lockComponentSignatures . libraryComponent) (concat libraries)
  renames <- concat <$> traverse libraryRenames definite
  if null indefinite
    then pure ComponentLinks {linkInstantiations = [], linkRenames = renames}
    else do
      unless (null (lockComponentSignatures component)) $
        unsupported "an indefinite library that depends on another indefinite library"
      provided <- Map.unionsWith (++) <$> traverse libraryProvides definite
      instantiations <- traverse (instantiate provided) indefinite
      pure ComponentLinks {linkInstantiations = instantiations, linkRenames = renames}
  where
    info = lockComponentBuildInfo component
    name = renderLockComponentName (lockComponentName component)
    failure message = Left ("Backpack in `" ++ name ++ "`: " ++ message)
    unsupported what = failure (what ++ " is not supported")

    dependencyLibraries (Dependency packageName _ names) =
      [(packageName, libraryName) | libraryName <- NonEmptySet.toList names]

    localLibrary (packageName, libraryName) =
      traverse
        ( \found -> do
            unit <- localUnit packageName (componentNameOf libraryName)
            pure
              LocalLibrary
                { libraryPackage = packageName
                , libraryComponent = found
                , libraryUnitId = unit
                , libraryMixins =
                    [ mixinIncludeRenaming mixin
                    | mixin <- mixins info
                    , mixinPackageName mixin == packageName
                    , mixinLibraryName mixin == libraryName
                    ]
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

    -- Names under which a library's modules are visible, with their origin.
    visibleModules library =
      case libraryMixins library of
        [] -> pure (map (\m -> (m, m)) own)
        renamings -> concat <$> traverse (visibleThrough own) renamings
      where
        own = lockComponentModules (libraryComponent library)

    visibleThrough own renaming = do
      unless (isDefault (includeRequiresRn renaming)) $ unsupported "`requires` renaming in mixins"
      pure $ case includeProvidesRn renaming of
        DefaultRenaming -> map (\m -> (m, m)) own
        HidingRenaming hidden -> [(m, m) | m <- own, m `notElem` map prettyShow hidden]
        ModuleRenaming pairs -> [(prettyShow from, prettyShow to) | (from, to) <- pairs]

    libraryRenames library
      | null (libraryMixins library) = pure []
      | otherwise = do
          visible <- visibleModules library
          pure [IncludeRename {renameUnitId = libraryUnitId library, renameModules = visible}]

    libraryProvides library = do
      visible <- visibleModules library
      pure $
        Map.fromList
          [ ( exposed
            , [ Provider
                  { providerUnitId = libraryUnitId library
                  , providerPackage = prettyShow (libraryPackage library)
                  , providerComponent = renderLockComponentName (lockComponentName (libraryComponent library))
                  , providerModule = original
                  }
              ]
            )
          | (original, exposed) <- visible
          ]

    instantiate provided library = do
      _ <- traverse (visibleThrough []) (libraryMixins library)
      when (any (not . isDefault . includeProvidesRn) (libraryMixins library)) $
        unsupported "renaming the modules of an indefinite library"
      holes <- traverse (fill provided) (lockComponentSignatures (libraryComponent library))
      substitution <- Map.fromList <$> traverse holeModule holes
      let base = libraryUnitId library
          unit = prettyShow (unDefUnitId (mkDefUnitId (mkComponentId base) substitution))
      unless (any ((== unit) . renderUnitId) (resolvedInstantiations plan) && (base ++ "+") `isPrefixOf` unit) $
        failure ("computed unit `" ++ unit ++ "` was not solved; run `repent`")
      pure
        Instantiation
          { instantiationUnitId = unit
          , instantiationPackage = prettyShow (libraryPackage library)
          , instantiationComponent = renderLockComponentName (lockComponentName (libraryComponent library))
          , instantiationHoles = sortOn fst holes
          }

    fill provided hole =
      case Map.lookup hole provided of
        Just [provider] -> Right (hole, provider)
        Just _ -> failure ("signature `" ++ hole ++ "` has several implementations")
        Nothing -> failure ("no local dependency implements signature `" ++ hole ++ "`")

    holeModule (hole, provider) = do
      holeName <- moduleName hole
      implementation <- moduleName (providerModule provider)
      pure (holeName, Module (unsafeMkDefUnitId (mkUnitId (providerUnitId provider))) implementation)

    moduleName :: String -> Either String ModuleName
    moduleName value = maybe (failure ("invalid module name `" ++ value ++ "`")) Right (simpleParsec value)

isDefault :: ModuleRenaming -> Bool
isDefault DefaultRenaming = True
isDefault _ = False

componentNameOf :: LibraryName -> String
componentNameOf LMainLibName = "lib"
componentNameOf (LSubLibName name) = "lib:" ++ prettyShow name
