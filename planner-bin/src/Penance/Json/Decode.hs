module Penance.Json.Decode
  ( Fields
  , asArray
  , asBool
  , asObject
  , asString
  , field
  , optional
  , optionalArray
  , optionalBoolMap
  , optionalMap
  , optionalObject
  , optionalString
  , rejectUnknown
  , requiredArray
  , requiredBool
  , requiredObject
  , requiredParsed
  , requiredString
  , stringArray
  )
where

import Distribution.Parsec (Parsec, simpleParsec)
import Penance.Json (Json (..))

type Fields = [(String, Json)]

asObject :: String -> Json -> Either String Fields
asObject _ (JsonObject fields) = Right fields
asObject context other = Left (context ++ " must be an object, got " ++ show other)

asArray :: String -> Json -> Either String [Json]
asArray _ (JsonArray values) = Right values
asArray context other = Left (context ++ " must be an array, got " ++ show other)

asBool :: String -> Json -> Either String Bool
asBool _ (JsonBool value) = Right value
asBool context other = Left (context ++ " must be a boolean, got " ++ show other)

asString :: String -> Json -> Either String String
asString _ (JsonString value) = Right value
asString context other = Left (context ++ " must be a string, got " ++ show other)

field :: String -> Fields -> Either String Json
field name fields =
  maybe (Left ("missing required JSON field `" ++ name ++ "`")) Right (lookup name fields)

stringArray :: String -> Json -> Either String [String]
stringArray context value = asArray context value >>= traverse (asString context)

requiredString :: String -> Fields -> Either String String
requiredString name fields = field name fields >>= asString name

requiredBool :: String -> Fields -> Either String Bool
requiredBool name fields = field name fields >>= asBool name

requiredObject :: String -> Fields -> Either String Fields
requiredObject name fields = field name fields >>= asObject name

-- | A string that is a value of Cabal's.
requiredParsed :: Parsec a => String -> Fields -> Either String a
requiredParsed name fields = do
  value <- requiredString name fields
  maybe (Left (name ++ " is invalid: `" ++ value ++ "`")) Right (simpleParsec value)

-- | A field that may also be left out or null.
optional :: String -> (Json -> Either String a) -> Fields -> Either String (Maybe a)
optional name parser fields =
  case lookup name fields of
    Nothing -> Right Nothing
    Just JsonNull -> Right Nothing
    Just value -> Just <$> parser value

optionalString :: String -> Fields -> Either String (Maybe String)
optionalString name = optional name (asString name)

requiredArray :: String -> (Json -> Either String a) -> Fields -> Either String [a]
requiredArray name parser fields = field name fields >>= asArray name >>= traverse parser

optionalArray :: String -> (Json -> Either String a) -> Fields -> Either String [a]
optionalArray name parser = fmap concat . optional name (\value -> asArray name value >>= traverse parser)

optionalObject :: String -> Fields -> Either String Fields
optionalObject name = fmap concat . optional name (asObject name)

-- | The fields of an object, whose names the parser gets for its errors.
optionalMap :: String -> (String -> Json -> Either String a) -> Fields -> Either String [(String, a)]
optionalMap name parser fields =
  optionalObject name fields >>= traverse (\(key, value) -> (,) key <$> parser (name ++ "." ++ key) value)

optionalBoolMap :: String -> Fields -> Either String [(String, Bool)]
optionalBoolMap name = optionalMap name asBool

rejectUnknown :: String -> [String] -> Fields -> Either String ()
rejectUnknown context allowed fields =
  case [name | (name, _) <- fields, name `notElem` allowed] of
    name : _ -> Left (context ++ " contains unknown field `" ++ name ++ "`")
    [] -> Right ()
