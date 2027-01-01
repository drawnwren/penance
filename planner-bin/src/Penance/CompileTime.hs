-- | Which modules make GHC run code while it compiles them: those with splices
-- or annotations, and those that use a plugin. They need the code of what they
-- import, and not only its interface.
module Penance.CompileTime
  ( SourcePragmas
  , sourcePragmas
  , runsCode
  , extensionsOf
  )
where

import qualified Data.ByteString as BS
import qualified Data.ByteString.Char8 as Char8
import Data.Char (toLower)
import Data.List (isPrefixOf, stripPrefix)
import Data.Maybe (mapMaybe)
import Penance.List (splitOn, trim)

-- | What the pragmas of a source file say.
data SourcePragmas = SourcePragmas
  { -- | The flags it adds to those of its component.
    pragmaFlags :: [String]
  , pragmaAnnotations :: Bool
  }
  deriving (Eq, Show)

instance Semigroup SourcePragmas where
  SourcePragmas flags annotations <> SourcePragmas moreFlags moreAnnotations =
    SourcePragmas (flags <> moreFlags) (annotations || moreAnnotations)

instance Monoid SourcePragmas where
  mempty = SourcePragmas [] False

sourcePragmas :: BS.ByteString -> SourcePragmas
sourcePragmas = foldMap pragma . pragmaBodies
  where
    pragma body =
      case break (`elem` " \t\r\n") (trim body) of
        (keyword, arguments) -> case map toLower keyword of
          "language" -> mempty {pragmaFlags = ["-X" ++ extension | extension <- map trim (splitOn ',' arguments), not (null extension)]}
          "options_ghc" -> mempty {pragmaFlags = words arguments}
          "ann" -> mempty {pragmaAnnotations = True}
          _ -> mempty

-- | The text of each pragma. Only that becomes a `String`: whole files are slow.
pragmaBodies :: BS.ByteString -> [String]
pragmaBodies source =
  case BS.breakSubstring (Char8.pack "{-#") source of
    (_, start)
      | BS.null start -> []
      | otherwise ->
          let (body, end) = BS.breakSubstring (Char8.pack "#-}") (BS.drop 3 start)
           in if BS.null end then [] else Char8.unpack body : pragmaBodies (BS.drop 3 end)

-- | Whether GHC runs code for a module with these pragmas, in a component that
-- is compiled with these flags.
runsCode :: [String] -> SourcePragmas -> Bool
runsCode flags pragmas = pragmaAnnotations pragmas || any runs (flags ++ pragmaFlags pragmas)
  where
    runs flag = flag `elem` ["-XQuasiQuotes", "-XTemplateHaskell", "-XTemplateHaskellQuotes"] || "-fplugin" `isPrefixOf` flag

-- | The extensions that the flags and the pragmas turn on or off, in order.
extensionsOf :: [String] -> SourcePragmas -> [String]
extensionsOf flags pragmas = mapMaybe (stripPrefix "-X") (flags ++ pragmaFlags pragmas)
