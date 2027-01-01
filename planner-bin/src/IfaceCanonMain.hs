{-# LANGUAGE CPP #-}
{-# LANGUAGE ScopedTypeVariables #-}

module Main (main) where

import Control.Exception (SomeException, displayException, try)
import Control.Monad (forM_, unless, when)
import Data.List (isSuffixOf, sort)
#if !MIN_VERSION_ghc(9,14,0)
import Data.List (isPrefixOf)
#endif
import Data.Word (Word32)
#if !MIN_VERSION_ghc(9,14,0)
import GHC.Data.FastString (unpackFS)
#endif
import GHC.Fingerprint (Fingerprint)
import GHC.Iface.Binary
  ( CompressionIFace (NormalCompression)
  , TraceBinIFace (QuietBinIFace)
  , getIfaceWithExtFields
  , putIfaceWithExtFields
  )
import GHC.Iface.Recomp.Binary (computeFingerprint, putNameLiterally)
#if MIN_VERSION_ghc(9,14,0)
import GHC.Types.Name.Cache (NameCache, newNameCache)
#else
import GHC.Types.Name.Cache (NameCache, initNameCache)
#endif
#if MIN_VERSION_ghc(9,14,0)
import GHC.Unit.Module.ModIface
#else
import GHC.Unit.Module.Deps (Usage (UsageFile), usg_file_path)
import GHC.Unit.Module.ModIface
  ( ModIface
  , ModIfaceBackend (..)
  , mi_final_exts
  , mi_src_hash
  , mi_usages
  , set_mi_extra_decls
  , set_mi_final_exts
  , set_mi_src_hash
  , set_mi_usages
  )
#endif
import GHC.Utils.Binary
  ( Binary (get, put_)
  , FixedLengthEncoding
  , ReadBinHandle
  , openBinMem
  , readBinMem
  , writeBinMem
  )
import System.Directory (createDirectoryIfMissing, doesDirectoryExist, listDirectory)
import System.Environment (getArgs)
import System.Exit (die)

data Options = Options
  { optInput :: FilePath
  , optOutput :: FilePath
  , optExpectedVersion :: String
  , optDependencyInterfaces :: [FilePath]
  , optDroppedFilePrefixes :: [FilePath]
  }

data IfaceHeader = IfaceHeader
  { headerMagic :: FixedLengthEncoding Word32
  , headerVersion :: String
  , headerWay :: String
  }

main :: IO ()
main = do
  args <- getArgs
  result <- try $ case args of
    ["--tree", input, output, "--expect-version", version] -> canonicalizeTree input output version
    _ -> canonicalize =<< parseOptions args
  case result of
    Left (err :: SomeException) -> die ("penance-iface-canon: " ++ displayException err)
    Right () -> pure ()

-- | Every interface under INPUT, to the same relative path under OUTPUT. One
-- process for a whole library avoids starting the runtime per module.
canonicalizeTree :: FilePath -> FilePath -> String -> IO ()
canonicalizeTree input output version = do
  createDirectoryIfMissing True output
  entries <- sort <$> listDirectory input
  forM_ entries $ \entry -> do
    let source = input <> "/" <> entry
        target = output <> "/" <> entry
    isDirectory <- doesDirectoryExist source
    if isDirectory
      then canonicalizeTree source target version
      else
        when (".hi" `isSuffixOf` entry || ".dyn_hi" `isSuffixOf` entry) $
          canonicalize (Options source target version [] [])

canonicalize :: Options -> IO ()
canonicalize options = do
  nameCache <- emptyNameCache
  (header, iface) <- readIfaceUnchecked nameCache (optInput options)
  unless (headerVersion header == optExpectedVersion options) $
    fail $
      "interface version mismatch: expected "
        ++ optExpectedVersion options
        ++ ", got "
        ++ headerVersion header
  let abiHash = moduleAbiHash iface
  interfaceHash <- fingerprint (abiHash, sort (optDependencyInterfaces options))
  writeIfaceWithHeader header (withInterfaceHash options interfaceHash iface) (optOutput options)
  putStrLn $
    "penance-iface-canon: ABI "
      ++ show abiHash
      ++ ", interface "
      ++ show interfaceHash

readIfaceUnchecked :: NameCache -> FilePath -> IO (IfaceHeader, ModIface)
readIfaceUnchecked nameCache path = do
  handle <- readBinMem path
  magic <- get handle
  version <- get handle
  way <- get handle
  let header =
        IfaceHeader
          { headerMagic = magic
          , headerVersion = version
          , headerWay = way
          }
  iface <- readIfaceBody nameCache handle
  pure (header, iface)

writeIfaceWithHeader :: IfaceHeader -> ModIface -> FilePath -> IO ()
writeIfaceWithHeader header iface path = do
  handle <- openBinMem (1024 * 1024)
  put_ handle (headerMagic header)
  put_ handle (headerVersion header)
  put_ handle (headerWay header)
#if !MIN_VERSION_ghc(9,14,0)
  put_ handle (mi_src_hash iface)
#endif
  putIfaceWithExtFields QuietBinIFace NormalCompression handle iface
  writeBinMem handle path

emptyNameCache :: IO NameCache
fingerprint :: (Binary a) => a -> IO Fingerprint
readIfaceBody :: NameCache -> ReadBinHandle -> IO ModIface
moduleAbiHash :: ModIface -> Fingerprint

-- | Replace the interface hash, and drop what depends on the module's source
-- rather than on what importers see. That includes the Core of all bindings,
-- which `-fwrite-if-simplified-core` adds for later builds of the same component.
-- GHC keeps the serialised bytes with an interface and would write them back
-- unchanged; both versions discard them.
withInterfaceHash :: Options -> Fingerprint -> ModIface -> ModIface
#if MIN_VERSION_ghc(9,14,0)
emptyNameCache = newNameCache

fingerprint = pure . computeFingerprint putNameLiterally

readIfaceBody = getIfaceWithExtFields

moduleAbiHash = mi_mod_hash

-- GHC exports no setter for the hash, so this rebuilds the interface. Source
-- hashes, flags and usages are one optional part, for recompiling the module
-- itself; leaving it out is what `-fno-write-if-self-recomp` does.
withInterfaceHash _options interfaceHash iface =
  completePartialModIface
    partial
    interfaceHash
    (mi_decls iface)
    Nothing
    (mi_abi_hashes iface)
    IfaceCache
      { mi_cache_decl_warn_fn = mi_decl_warn_fn iface
      , mi_cache_export_warn_fn = mi_export_warn_fn iface
      , mi_cache_fix_fn = mi_fix_fn iface
      , mi_cache_hash_fn = mi_hash_fn iface
      }
  where
    partial =
      set_mi_mod_info (mi_mod_info iface)
        . set_mi_deps (mi_deps iface)
        . set_mi_exports (mi_exports iface)
        . set_mi_fixities (mi_fixities iface)
        . set_mi_warns (mi_warns iface)
        . set_mi_anns (mi_anns iface)
        . set_mi_defaults (mi_defaults iface)
        . set_mi_insts (mi_insts iface)
        . set_mi_fam_insts (mi_fam_insts iface)
        . set_mi_rules (mi_rules iface)
        . set_mi_trust (mi_trust iface)
        . set_mi_trust_pkg (mi_trust_pkg iface)
        . set_mi_complete_matches (mi_complete_matches iface)
        . set_mi_docs (mi_docs iface)
        . set_mi_top_env (mi_top_env iface)
        . set_mi_ext_fields (mi_ext_fields iface)
        . set_mi_self_recomp Nothing
        $ emptyPartialModIface (mi_module iface)
#else
emptyNameCache = initNameCache 'p' []

fingerprint = computeFingerprint putNameLiterally

readIfaceBody nameCache handle = do
  sourceHash <- get handle
  set_mi_src_hash sourceHash <$> getIfaceWithExtFields nameCache handle

moduleAbiHash = mi_mod_hash . mi_final_exts

withInterfaceHash options interfaceHash iface =
  set_mi_src_hash (moduleAbiHash iface)
    . set_mi_extra_decls Nothing
    . set_mi_final_exts (mi_final_exts iface) {mi_iface_hash = interfaceHash}
    . set_mi_usages (filter (not . shouldDropUsage (optDroppedFilePrefixes options)) (mi_usages iface))
    $ iface
#endif

parseOptions :: [String] -> IO Options
parseOptions = go Nothing Nothing Nothing [] []
  where
    go input output version dependencies droppedPrefixes args =
      case args of
        [] ->
          case (input, output, version) of
            (Just inputPath, Just outputPath, Just expectedVersion) ->
              pure
                Options
                  { optInput = inputPath
                  , optOutput = outputPath
                  , optExpectedVersion = expectedVersion
                  , optDependencyInterfaces = dependencies
                  , optDroppedFilePrefixes = droppedPrefixes
                  }
            _ -> usage
        "--input" : value : rest ->
          go (Just value) output version dependencies droppedPrefixes rest
        "--output" : value : rest ->
          go input (Just value) version dependencies droppedPrefixes rest
        "--expect-version" : value : rest ->
          go input output (Just value) dependencies droppedPrefixes rest
        "--dependency-interface" : value : rest ->
          go input output version (value : dependencies) droppedPrefixes rest
        "--drop-dependent-file-prefix" : value : rest ->
          go input output version dependencies (value : droppedPrefixes) rest
        _ -> usage

    usage =
      die $
        unlines
          [ "usage: penance-iface-canon --input INPUT.hi --output OUTPUT.hi"
          , "                           --expect-version VERSION"
          , "                           [--dependency-interface PATH ...]"
          , "                           [--drop-dependent-file-prefix PATH ...]"
          ]

#if !MIN_VERSION_ghc(9,14,0)
shouldDropUsage :: [FilePath] -> Usage -> Bool
shouldDropUsage prefixes usage =
  case usage of
    UsageFile {} ->
      let path = unpackFS (usg_file_path usage)
       in any (`isPrefixOf` path) prefixes
            && (".o" `isSuffixOf` path || ".dyn_o" `isSuffixOf` path)
    _ -> False
#endif
