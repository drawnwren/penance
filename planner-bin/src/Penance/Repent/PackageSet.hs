module Penance.Repent.PackageSet
  ( PackageSet
  , decodePackageSet
  , packageSetCompiler
  , packageSetConstraints
  , extendPackageSetWithPlan
  , packageSetFromPlan
  , packageSetHash
  , packageSetIndexState
  , packageSetNix
  , packageSetStackage
  , validatePackageSetPlan
  )
where

import Control.Monad (forM_, unless, when, zipWithM_)
import Data.Function (on)
import Data.List (groupBy, intercalate, nub, sortOn)
import Distribution.Pretty (prettyShow)
import Penance.BoundRelaxation (RelaxedBound)
import Penance.ResolvedPlan
  ( ExternalSource (..)
  , ExternalUnit (..)
  , ResolvedPlan (..)
  , renderFlagAssignment
  , renderHackageUrl
  , renderSdistHash
  )
import Penance.Json (Json (..))
import qualified Penance.Json as Json
import Penance.Json.Decode
  ( asObject
  , optionalBoolMap
  , optionalString
  , rejectUnknown
  , requiredObject
  , requiredString
  )
import Penance.Repent.Recipe (decodeRelaxedBounds, flagAssignmentJson, recipeHash, relaxedBoundsField)
import Penance.Sha256 (sha256Hex)
import Penance.Types
  ( CompilerId (..)
  , IndexState (..)
  , renderCompilerId
  , renderIndexState
  )

data PackageSet = PackageSet
  { packageSetCompiler :: CompilerId
  , packageSetIndexState :: IndexState
  , packageSetStackage :: Maybe String
  , -- | In the order of `recipeKey`, without duplicates.
    packageSetPackages :: [PackageRecipe]
  }
  deriving (Eq, Show)

data PackageRecipe = PackageRecipe
  { recipeName :: String
  , recipeVersion :: String
  , recipeFlags :: [(String, Bool)]
  , recipeRelaxedBounds :: [RelaxedBound]
  , recipeSdistUrl :: String
  , recipeSdistSha256 :: String
  }
  deriving (Eq, Show)

recipeFlagHash :: PackageRecipe -> String
recipeFlagHash recipe = recipeHash (recipeFlags recipe) (recipeRelaxedBounds recipe)

recipePackage :: PackageRecipe -> String
recipePackage recipe = recipeName recipe ++ "-" ++ recipeVersion recipe

recipeNixExpression :: PackageRecipe -> FilePath
recipeNixExpression recipe = recipePackage recipe ++ "-" ++ recipeFlagHash recipe ++ ".nix"

recipeKey :: PackageRecipe -> (String, String, String)
recipeKey recipe = (recipeName recipe, recipeVersion recipe, recipeFlagHash recipe)

packageSetFromPlan :: CompilerId -> IndexState -> Maybe String -> ResolvedPlan -> Either String PackageSet
packageSetFromPlan compiler indexState stackage = fmap (PackageSet compiler indexState stackage) . collect . planRecipes

extendPackageSetWithPlan :: PackageSet -> ResolvedPlan -> Either String PackageSet
extendPackageSetWithPlan packageSet plan = do
  recipes <- collect (packageSetPackages packageSet ++ planRecipes plan)
  pure packageSet {packageSetPackages = recipes}

-- | A set has one version of each package, from one source.
collect :: [PackageRecipe] -> Either String [PackageRecipe]
collect recipes = recipes' <$ zipWithM_ check recipes' (drop 1 recipes')
  where
    -- Components of one package are separate units that share a recipe.
    recipes' = nub (sortOn recipeKey recipes)
    check one other
      | recipeName one /= recipeName other = Right ()
      | recipeVersion one /= recipeVersion other = Left ("package set contains multiple versions of `" ++ recipeName one ++ "`")
      | recipeSource one /= recipeSource other = Left ("package set contains two sources of `" ++ recipePackage one ++ "`")
      | otherwise = Right ()
    recipeSource recipe = (recipeSdistUrl recipe, recipeSdistSha256 recipe)

-- | The Hackage packages of a plan.
planRecipes :: ResolvedPlan -> [PackageRecipe]
planRecipes plan =
  [ PackageRecipe
      { recipeName = prettyShow (externalUnitName unit)
      , recipeVersion = prettyShow (externalUnitVersion unit)
      , recipeFlags = renderFlagAssignment (externalUnitFlags unit)
      , recipeRelaxedBounds = externalUnitRelaxedBounds unit
      , recipeSdistUrl = renderHackageUrl url
      , recipeSdistSha256 = renderSdistHash sha256
      }
  | unit <- resolvedExternalUnits plan
  , HackageSdist url sha256 <- [externalUnitSource unit]
  ]

decodePackageSet :: String -> Either String PackageSet
decodePackageSet contents = do
  root <- Json.parseJson contents >>= asObject "package set"
  rejectUnknown "package set" ["schema", "compiler", "indexState", "stackage", "packages"] root
  schema <- requiredString "schema" root
  unless (schema == "penance/package-set/2") (Left "package set schema must be `penance/package-set/2`")
  compiler <- CompilerId <$> requiredString "compiler" root
  indexState <- IndexState <$> requiredString "indexState" root
  stackage <- optionalString "stackage" root
  recipes <- requiredObject "packages" root >>= traverse decodePackage >>= collect . concat
  pure (PackageSet compiler indexState stackage recipes)

packageSetValue :: PackageSet -> Json
packageSetValue packageSet =
  Json.object
    [ ("compiler", Json.string (renderCompilerId (packageSetCompiler packageSet)))
    , ("indexState", Json.string (renderIndexState (packageSetIndexState packageSet)))
    , ("packages", Json.object (map packageJson (groupBy ((==) `on` recipeName) (packageSetPackages packageSet))))
    , ("schema", Json.string "penance/package-set/2")
    , ("stackage", maybe Json.JsonNull Json.string (packageSetStackage packageSet))
    ]

packageSetNix :: PackageSet -> String
packageSetNix packageSet = renderNix 0 (packageSetValue packageSet) ++ "\n"

-- | The same as `packageSetHashFor` in `nix/package-set.nix`.
packageSetHash :: PackageSet -> String
packageSetHash packageSet = "sha256:" ++ sha256Hex (Json.renderJson (Json.sortKeys (packageSetValue packageSet)))

packageSetConstraints :: PackageSet -> [String]
packageSetConstraints packageSet =
  nub ["any." ++ recipeName recipe ++ "==" ++ recipeVersion recipe | recipe <- packageSetPackages packageSet]

validatePackageSetPlan :: PackageSet -> ResolvedPlan -> Either String ()
validatePackageSetPlan packageSet plan =
  forM_ (planRecipes plan) $ \recipe ->
    unless (recipe `elem` packageSetPackages packageSet) . Left $
      "package set does not permit solved Hackage unit `"
        ++ recipePackage recipe
        ++ "` with these flags and relaxed bounds: recipe `"
        ++ recipeFlagHash recipe
        ++ "`"

decodePackage :: (String, Json) -> Either String [PackageRecipe]
decodePackage (name, value) = do
  fields <- asObject context value
  rejectUnknown context ["version", "recipes"] fields
  version <- requiredString "version" fields
  requiredObject "recipes" fields >>= traverse (decodeRecipe context name version)
  where
    context = "package-set package `" ++ name ++ "`"

decodeRecipe :: String -> String -> String -> (String, Json) -> Either String PackageRecipe
decodeRecipe context name version (key, value) = do
  fields <- asObject context value
  rejectUnknown context ["flags", "flagHash", "nixExpression", "relaxedBounds", "sdist"] fields
  sdist <- requiredObject "sdist" fields
  rejectUnknown (context ++ " sdist") ["url", "sha256"] sdist
  recipe <-
    PackageRecipe name version . sortOn fst
      <$> optionalBoolMap "flags" fields
      <*> decodeRelaxedBounds fields
      <*> requiredString "url" sdist
      <*> requiredString "sha256" sdist
  -- The Nix side reads these, so they must be what the rest of the file says.
  flagHash <- requiredString "flagHash" fields
  nixExpression <- requiredString "nixExpression" fields
  unless (all (== recipeFlagHash recipe) [key, flagHash]) (Left (context ++ " has an invalid flagHash"))
  unless (nixExpression == recipeNixExpression recipe) (Left (context ++ " has an invalid nixExpression"))
  when (any null [name, version, recipeSdistUrl recipe, recipeSdistSha256 recipe]) $
    Left (context ++ " has an empty name, version, URL or hash")
  pure recipe

packageJson :: [PackageRecipe] -> (String, Json)
packageJson recipes =
  ( concatMap recipeName (take 1 recipes)
  , Json.object
      [ ("recipes", Json.object [(recipeFlagHash recipe, recipeJson recipe) | recipe <- recipes])
      , ("version", Json.string (concatMap recipeVersion (take 1 recipes)))
      ]
  )

recipeJson :: PackageRecipe -> Json
recipeJson recipe =
  Json.object $
    [ ("flagHash", Json.string (recipeFlagHash recipe))
    , ("flags", flagAssignmentJson (recipeFlags recipe))
    , ("nixExpression", Json.string (recipeNixExpression recipe))
    , ( "sdist"
      , Json.object
          [ ("sha256", Json.string (recipeSdistSha256 recipe))
          , ("url", Json.string (recipeSdistUrl recipe))
          ]
      )
    ]
      ++ relaxedBoundsField (recipeRelaxedBounds recipe)

renderNix :: Int -> Json -> String
renderNix indent value =
  case value of
    JsonObject [] -> "{ }"
    JsonObject fields ->
      "{\n"
        ++ intercalate "\n"
          [ spaces (indent + 2)
              ++ renderNixString name
              ++ " = "
              ++ renderNix (indent + 2) fieldValue
              ++ ";"
          | (name, fieldValue) <- fields
          ]
        ++ "\n"
        ++ spaces indent
        ++ "}"
    JsonArray [] -> "[ ]"
    JsonArray values ->
      "[\n"
        ++ intercalate "\n" [spaces (indent + 2) ++ renderNix (indent + 2) item | item <- values]
        ++ "\n"
        ++ spaces indent
        ++ "]"
    JsonString text -> renderNixString text
    JsonBool True -> "true"
    JsonBool False -> "false"
    JsonNull -> "null"
    JsonNumber number -> number

renderNixString :: String -> String
renderNixString value = '"' : escape value ++ "\""
  where
    escape input =
      case input of
        [] -> []
        '$' : '{' : rest -> "\\${" ++ escape rest
        '"' : rest -> "\\\"" ++ escape rest
        '\\' : rest -> "\\\\" ++ escape rest
        '\n' : rest -> "\\n" ++ escape rest
        '\r' : rest -> "\\r" ++ escape rest
        '\t' : rest -> "\\t" ++ escape rest
        char : rest -> char : escape rest

spaces :: Int -> String
spaces count = replicate count ' '
