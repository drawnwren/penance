-- | What identifies one way of building a Hackage package. Lock units, package
-- sets, and generated expression names all use this.
module Penance.Repent.Recipe
  ( recipeHash
  , flagAssignmentJson
  , relaxedBoundsField
  , decodeRelaxedBounds
  )
where

import Data.List (sortOn)
import Distribution.Parsec (Parsec, simpleParsec)
import Distribution.Pretty (prettyShow)
import Penance.Blake3 (hashHex)
import Penance.BoundRelaxation (RelaxedBound (..))
import Penance.Json (Json)
import qualified Penance.Json as Json
import Penance.Json.Decode (Fields, asObject, optionalArray, rejectUnknown, requiredArray, requiredString)

-- | Hashes the flags alone when nothing is relaxed, so those recipes keep the
-- names they had before relaxations existed.
recipeHash :: [(String, Bool)] -> [RelaxedBound] -> String
recipeHash flags relaxed =
  take 12 . hashHex . Json.renderJson $
    case relaxedBoundsField relaxed of
      [] -> flagAssignmentJson flags
      field -> Json.object (("flags", flagAssignmentJson flags) : field)

flagAssignmentJson :: [(String, Bool)] -> Json
flagAssignmentJson assignment = Json.object [(name, Json.bool enabled) | (name, enabled) <- sortOn fst assignment]

relaxedBoundsField :: [RelaxedBound] -> [(String, Json)]
relaxedBoundsField [] = []
relaxedBoundsField relaxed = [("relaxedBounds", Json.array (map boundJson relaxed))]
  where
    boundJson bound =
      Json.object
        [ ("dependency", Json.string (prettyShow (relaxedDependency bound)))
        , ("selectedVersion", Json.string (prettyShow (relaxedVersion bound)))
        , ( "ranges"
          , Json.array
              [ Json.object [("original", Json.string (prettyShow original)), ("relaxed", Json.string (prettyShow wider))]
              | (original, wider) <- relaxedRanges bound
              ]
          )
        ]

decodeRelaxedBounds :: Fields -> Either String [RelaxedBound]
decodeRelaxedBounds = optionalArray "relaxedBounds" $ \value -> do
  fields <- asObject "relaxed bound" value
  rejectUnknown "relaxed bound" ["dependency", "selectedVersion", "ranges"] fields
  RelaxedBound
    <$> parsed "dependency" fields
    <*> parsed "selectedVersion" fields
    <*> requiredArray "ranges" decodeRange fields
  where
    decodeRange value = do
      fields <- asObject "relaxed range" value
      rejectUnknown "relaxed range" ["original", "relaxed"] fields
      (,) <$> parsed "original" fields <*> parsed "relaxed" fields

parsed :: Parsec a => String -> Fields -> Either String a
parsed name fields = do
  value <- requiredString name fields
  maybe (Left ("invalid " ++ name ++ " `" ++ value ++ "`")) Right (simpleParsec value)
