module Penance.CabalPlan
  ( CabalPlanRequest (..)
  , ResolvedPlan (..)
  , LocalComponentUnit (..)
  , ExternalSource (..)
  , ExternalUnit (..)
  , HackageUrl (..)
  , SdistHash (..)
  , UnitId
  , mkUnitId
  , renderUnitId
  , FlagAssignment
  , flagAssignment
  , renderFlagAssignment
  , decodeResolvedPlan
  , resolvePlan
  , withTemporaryDirectory
  ) where

import Control.Exception (bracket)
import Control.Monad (unless)
import Data.Bits ((.&.), (.|.), shiftL, shiftR)
import Data.Char (digitToInt, isHexDigit)
import Data.List (isInfixOf, isPrefixOf, partition, sortOn)
import qualified Data.Map.Strict as Map
import qualified Data.Set as Set
import Distribution.Pretty (prettyShow)
import Distribution.System (ClassificationStrictness (Compat), Platform (..), classifyArch, classifyOS)
import Distribution.Types.PackageName (PackageName)
import Distribution.Version (Version)
import Penance.Json (Json, parseJson)
import Penance.Json.Decode (Fields, asObject, asString, optionalArray, optionalBoolMap, optionalMap, optionalObject, optionalString, optionalArray, requiredArray, requiredObject, requiredParsed, requiredString)
import Penance.List (sortNub)
import Penance.Repent.Patched (PatchedPackages, checkPatchedPackages, patchedConstraints, withPatchedRepository)
import Penance.ResolvedPlan
import Penance.Types (CompilerId, IndexState, renderCompilerId, renderIndexState)
import Penance.Utf8.IO (readUtf8File)
import System.Directory
  ( canonicalizePath
  , createDirectory
  , getTemporaryDirectory
  , removeFile
  , removePathForcibly
  )
import System.Exit (ExitCode (..))
import System.FilePath ((</>), takeDirectory)
import System.IO (hClose, openTempFile)
import System.Process (readProcessWithExitCode)

data CabalPlanRequest = CabalPlanRequest
  { planProject :: FilePath
  , planCompiler :: CompilerId
  , planGhcPkg :: FilePath
  , planCabal :: FilePath
  , planIndexState :: IndexState
  , planConstraints :: [String]
  , planInput :: Maybe FilePath
  , planPatched :: PatchedPackages
  }
  deriving (Eq, Show)

data Repository
  = RemoteRepository String
  | -- | Of @.cabal@ files that the project's Nix overrides change.
    PatchedRepository
  deriving (Eq, Ord, Show)

newtype HexSha256 = HexSha256 {renderHexSha256 :: String}
  deriving (Eq, Ord, Show)

data PlanUnitOrigin
  = LocalPlanUnit
  | HackagePlanUnit String Repository HexSha256 (Maybe String)
  | PreExistingPlanUnit
  deriving (Eq, Show)

data PlanComponent = PlanComponent
  { planComponentName :: String
  , planComponentDependencies :: [UnitId]
  , planComponentExecutableDependencies :: [UnitId]
  }
  deriving (Eq, Show)

data PlanUnit = PlanUnit
  { unitId :: UnitId
  , unitPackageName :: PackageName
  , unitPackageVersion :: Version
  , unitFlags :: FlagAssignment
  , unitComponent :: Maybe String
  , unitOrigin :: PlanUnitOrigin
  , unitDependencies :: [UnitId]
  , unitExecutableDependencies :: [UnitId]
  , unitInstantiatedWith :: [(String, UnitId)]
  , unitComponents :: [PlanComponent]
  }
  deriving (Eq, Show)

resolvePlan :: CabalPlanRequest -> IO (Either String ResolvedPlan)
resolvePlan request = do
  contents <-
    case planInput request of
      Just path -> readStrictFile path
      Nothing -> generatePlanJson request
  pure (decodeResolvedPlan (planCompiler request) contents >>= checkPatchedPackages (planPatched request))

decodeResolvedPlan :: CompilerId -> String -> Either String ResolvedPlan
decodeResolvedPlan compiler contents = do
  (platform, units) <- inPlan (decodePlan compiler contents)
  inPlan (externalPlanClosure platform units)
  where
    inPlan = either (Left . ("plan.json: " ++)) Right

generatePlanJson :: CabalPlanRequest -> IO String
generatePlanJson request =
  withTemporaryDirectory "repent-plan" $ \temporary -> do
    project <- canonicalizePath (planProject request)
    repositoryOptions <- withPatchedRepository (planPatched request) temporary
    let buildDirectory = temporary </> "dist-newstyle"
        planPath = buildDirectory </> "cache" </> "plan.json"
        ghc = takeDirectory (planGhcPkg request) </> "ghc"
        args =
          repositoryOptions
            ++ [ "build"
               , "all"
               , "--dry-run"
               , "--offline"
               , "--enable-tests"
               , "--enable-benchmarks"
               , "--project-dir=" ++ project
               , "--builddir=" ++ buildDirectory
               , "--index-state=" ++ renderIndexState (planIndexState request)
               , "--with-compiler=" ++ ghc
               , "--with-hc-pkg=" ++ planGhcPkg request
               ]
            ++ map ("--constraint=" ++) (planConstraints request ++ patchedConstraints (planPatched request))
    (status, stdout, stderr) <- readProcessWithExitCode (planCabal request) args ""
    case status of
      ExitSuccess -> readStrictFile planPath
      ExitFailure code ->
        ioError . userError $
          unlines
            [ "repent: cabal failed to produce plan.json (exit " ++ show code ++ ")"
            , "command: " ++ unwords (planCabal request : args)
            , stderr
            , stdout
            ]

decodePlan :: CompilerId -> String -> Either String (Platform, [PlanUnit])
decodePlan expectedCompiler contents = do
  root <- parseJson contents >>= asObject "the plan"
  _cabalVersion <- requiredString "cabal-version" root
  compiler <- requiredString "compiler-id" root
  unless (compiler == renderCompilerId expectedCompiler) . Left $
    "compiler mismatch: expected `" ++ renderCompilerId expectedCompiler ++ "`, got `" ++ compiler ++ "`"
  platform <-
    Platform
      <$> (classifyArch Compat <$> requiredString "arch" root)
      <*> (classifyOS Compat <$> requiredString "os" root)
  units <- requiredArray "install-plan" decodePlanUnit root
  pure (platform, units)

decodePlanUnit :: Json -> Either String PlanUnit
decodePlanUnit value = do
  fields <- asObject "install-plan unit" value
  unitType <- requiredString "type" fields
  identifier <- requiredString "id" fields >>= mkUnitId
  packageName <- requiredParsed "pkg-name" fields
  packageVersion <- requiredParsed "pkg-version" fields
  flags <- optionalBoolMap "flags" fields >>= flagAssignment
  component <- optionalString "component-name" fields
  instantiations <- optionalMap "instantiated-with" decodeUnitId fields
  components <- optionalObject "components" fields >>= traverse decodePlanComponent
  origin <- decodeOrigin unitType fields
  dependencies <- optionalArray "depends" (decodeUnitId "depends") fields
  executableDependencies <- optionalArray "exe-depends" (decodeUnitId "exe-depends") fields
  pure
    PlanUnit
      { unitId = identifier
      , unitPackageName = packageName
      , unitPackageVersion = packageVersion
      , unitFlags = flags
      , unitComponent = component
      , unitOrigin = origin
      , unitDependencies = sortNub (dependencies ++ concatMap planComponentDependencies components)
      , unitExecutableDependencies = sortNub (executableDependencies ++ concatMap planComponentExecutableDependencies components)
      , unitInstantiatedWith = sortOn fst instantiations
      , unitComponents = sortOn planComponentName components
      }

decodePlanComponent :: (String, Json) -> Either String PlanComponent
decodePlanComponent (name, value) = do
  fields <- asObject "install-plan component" value
  dependencies <- optionalArray "depends" (decodeUnitId "depends") fields
  executableDependencies <- optionalArray "exe-depends" (decodeUnitId "exe-depends") fields
  pure
    PlanComponent
      { planComponentName = name
      , planComponentDependencies = sortNub dependencies
      , planComponentExecutableDependencies = sortNub executableDependencies
      }

decodeUnitId :: String -> Json -> Either String UnitId
decodeUnitId name value = asString name value >>= mkUnitId

decodeOrigin :: String -> Fields -> Either String PlanUnitOrigin
decodeOrigin unitType fields =
  case unitType of
    "pre-existing" -> Right PreExistingPlanUnit
    "configured" -> do
      style <- requiredString "style" fields
      case style of
        "local" -> Right LocalPlanUnit
        "global" -> decodeRepositorySource style fields
        _ -> Left ("unsupported configured-unit style: `" ++ style ++ "`")
    _ -> Left ("unsupported install-plan unit type: `" ++ unitType ++ "`")

decodeRepositorySource :: String -> Fields -> Either String PlanUnitOrigin
decodeRepositorySource style fields = do
  source <- requiredObject "pkg-src" fields
  sourceType <- requiredString "type" source
  unless (sourceType == "repo-tar") . Left $
    ("unsupported external package source: `" ++ sourceType ++ "`")
  repository <- requiredObject "repo" source
  repositoryType <- requiredString "type" repository
  origin <-
    if repositoryType == "local-repo-no-index"
      then pure PatchedRepository
      else RemoteRepository <$> requiredString "uri" repository
  sha256 <- HexSha256 <$> requiredString "pkg-src-sha256" fields
  cabalSha256 <- optionalString "pkg-cabal-sha256" fields
  pure (HackagePlanUnit style origin sha256 cabalSha256)

externalPlanClosure :: Platform -> [PlanUnit] -> Either String ResolvedPlan
externalPlanClosure platform units =
  finish =<< walk Set.empty [] roots
  where
    unitsById = Map.fromList [(unitId unit, unit) | unit <- units]
    roots =
      sortNub
        [ dependency
        | unit <- units
        , unitOrigin unit == LocalPlanUnit
        , dependency <- allDependencies unit
        ]

    walk _ selected [] = Right selected
    walk visited selected (identifier : remaining)
      | Set.member identifier visited = walk visited selected remaining
      | otherwise =
          case Map.lookup identifier unitsById of
            Nothing -> Left ("there is no unit `" ++ renderUnitId identifier ++ "`")
            Just unit ->
              walk
                (Set.insert identifier visited)
                ([unit | unitOrigin unit /= LocalPlanUnit] ++ selected)
                (allDependencies unit ++ remaining)

    allDependencies unit = unitDependencies unit ++ unitExecutableDependencies unit

    finish selected = do
      externalUnits <- traverse externalUnitFromPlan (sortOn unitId selected)
      let externalIds = Set.fromList (map externalUnitId externalUnits)
      locals <-
        concat
          <$> traverse
            (localComponentsFromPlan externalIds)
            (filter ((== LocalPlanUnit) . unitOrigin) units)
      let (instantiated, components) = partition (isInstantiationIn locals) locals
      pure
        ResolvedPlan
          { resolvedExternalUnits = externalUnits
          , resolvedLocalComponents = sortOn (\unit -> (localUnitPackageName unit, localUnitComponent unit)) components
          , resolvedInstantiations = sortNub (map localUnitId instantiated)
          , resolvedPlatform = platform
          , resolvedLocalFlags =
              Map.fromList
                [ (unitPackageName unit, unitFlags unit)
                | unit <- units
                , unitOrigin unit == LocalPlanUnit
                ]
          }

-- | GHC names an instantiated unit after its indefinite unit plus a hash.
isInstantiationIn :: [LocalComponentUnit] -> LocalComponentUnit -> Bool
isInstantiationIn locals unit =
  any
    ( \other ->
        localUnitPackageName other == localUnitPackageName unit
          && localUnitComponent other == localUnitComponent unit
          && (renderUnitId (localUnitId other) ++ "+") `isPrefixOf` renderUnitId (localUnitId unit)
    )
    locals

localComponentsFromPlan :: Set.Set UnitId -> PlanUnit -> Either String [LocalComponentUnit]
localComponentsFromPlan externalIds unit =
  case (unitComponent unit, unitComponents unit) of
    (Just component, []) ->
      Right [localComponent component (unitDependencies unit) (unitExecutableDependencies unit)]
    (Nothing, components@(_ : _)) ->
      Right
        [ localComponent
            (planComponentName component)
            (planComponentDependencies component)
            (planComponentExecutableDependencies component)
        | component <- components
        ]
    (Just _, _ : _) ->
      Left ("local plan unit `" ++ identifier ++ "` has both component-name and components")
    (Nothing, []) ->
      Left ("local plan unit `" ++ identifier ++ "` has neither component-name nor components")
  where
    identifier = renderUnitId (unitId unit)
    localComponent component dependencies executableDependencies =
      LocalComponentUnit
        { localUnitId = unitId unit
        , localUnitPackageName = unitPackageName unit
        , localUnitComponent = component
        , localUnitExternalDepends = filter (`Set.member` externalIds) dependencies
        , localUnitExternalExeDepends = filter (`Set.member` externalIds) executableDependencies
        }


externalUnitFromPlan :: PlanUnit -> Either String ExternalUnit
externalUnitFromPlan unit = do
  source <-
    case unitOrigin unit of
      PreExistingPlanUnit -> Right GhcBoot
      HackagePlanUnit _ repository sha256 _ ->
        HackageSdist
          <$> hackageTarballUrl repository (unitPackageName unit) (unitPackageVersion unit)
          <*> (SdistHash <$> sha256Sri sha256)
      LocalPlanUnit -> Left "internal error: local unit escaped the external plan closure"
  pure
    ExternalUnit
      { externalUnitId = unitId unit
      , externalUnitName = unitPackageName unit
      , externalUnitVersion = unitPackageVersion unit
      , externalUnitFlags = unitFlags unit
      , externalUnitComponent = unitComponent unit
      , externalUnitStyle =
          case unitOrigin unit of
            HackagePlanUnit style _ _ _ -> style
            PreExistingPlanUnit -> "global"
            LocalPlanUnit -> "local"
      , externalUnitSource = source
      , externalUnitDepends = unitDependencies unit
      , externalUnitExeDepends = unitExecutableDependencies unit
      , externalUnitInstantiatedWith = unitInstantiatedWith unit
      , externalUnitCabalSha256 =
          case unitOrigin unit of
            HackagePlanUnit _ _ _ cabalSha256 -> cabalSha256
            _ -> Nothing
      , externalUnitPatched =
          case unitOrigin unit of
            HackagePlanUnit _ PatchedRepository _ _ -> True
            _ -> False
      , externalUnitRelaxedBounds = []
      }

hackageTarballUrl :: Repository -> PackageName -> Version -> Either String HackageUrl
hackageTarballUrl repository name version = do
  case repository of
    PatchedRepository -> pure ()
    RemoteRepository uri ->
      unless ("hackage.haskell.org" `isInfixOf` uri) . Left $
        ("penance.lock cannot represent non-Hackage repository `" ++ uri ++ "`")
  let packageId = prettyShow name ++ "-" ++ prettyShow version
  pure . HackageUrl $
    "https://hackage.haskell.org/package/"
      ++ packageId
      ++ "/"
      ++ packageId
      ++ ".tar.gz"

sha256Sri :: HexSha256 -> Either String String
sha256Sri hash = do
  bytes <- decodeHex (renderHexSha256 hash)
  unless (length bytes == 32) (Left "pkg-src-sha256 is not a 32-byte SHA-256 digest")
  pure ("sha256-" ++ encodeBase64 bytes)

decodeHex :: String -> Either String [Int]
decodeHex value =
  case value of
    [] -> Right []
    high : low : rest
      | isHexDigit high && isHexDigit low ->
          ((digitToInt high * 16 + digitToInt low) :) <$> decodeHex rest
    _ -> Left "pkg-src-sha256 is not an even-length hexadecimal digest"

encodeBase64 :: [Int] -> String
encodeBase64 bytes =
  case bytes of
    first : second : third : rest ->
      base64Digit (first `shiftR` 2)
        : base64Digit (((first .&. 3) `shiftL` 4) .|. (second `shiftR` 4))
        : base64Digit (((second .&. 15) `shiftL` 2) .|. (third `shiftR` 6))
        : base64Digit (third .&. 63)
        : encodeBase64 rest
    [first, second] ->
      [ base64Digit (first `shiftR` 2)
      , base64Digit (((first .&. 3) `shiftL` 4) .|. (second `shiftR` 4))
      , base64Digit ((second .&. 15) `shiftL` 2)
      , '='
      ]
    [first] ->
      [ base64Digit (first `shiftR` 2)
      , base64Digit ((first .&. 3) `shiftL` 4)
      , '='
      , '='
      ]
    [] -> []

base64Digit :: Int -> Char
base64Digit index =
  "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/" !! index

readStrictFile :: FilePath -> IO String
readStrictFile path = do
  contents <- readUtf8File path
  length contents `seq` pure contents

withTemporaryDirectory :: String -> (FilePath -> IO a) -> IO a
withTemporaryDirectory template =
  bracket create removePathForcibly
  where
    create = do
      parent <- getTemporaryDirectory
      (path, handle) <- openTempFile parent template
      hClose handle
      removeFile path
      createDirectory path
      pure path
