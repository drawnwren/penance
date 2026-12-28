module SplicesTest (spliceTests) where

import qualified Data.ByteString.Char8 as Char8
import qualified Data.Map.Lazy as Map
import qualified Data.Set as Set
import Penance.Splices (SourceModule (..), splicedModules)
import Test.Tasty (TestTree, testGroup)
import Test.Tasty.HUnit (testCase, (@?=))

spliceTests :: TestTree
spliceTests =
  testGroup
    "modules that splices run"
    [ found "a listed import" [] ["import Control.Lens (makeLenses)", "import Local.Types", "import qualified Local.TH as TH", "makeLenses ''Foo"]
    , found "an open import that no local module can shadow" [] ["import Control.Lens", "import Local.Types", "makeLenses ''Foo", "x = TH.y"]
    , found "names in quotes, strings and comments" [] ["import Quoter (sql)", "import Local.TH", "x = mkThing 1 -- $(mkThing)", "y = \"$(mkThing)\" ++ ['\"', '\\'', '$'] ++ [sql| $(mkThing) |]", "{- $(mkThing) {- -} $(mkThing) -}"]
    , found "a quoted name" [] ["import Language.Haskell.TH (nameBase)", "import Local.TH", "x = $(nameBase 'mkThing)"]
    , found "a top-level splice" ["Local.TH"] ["import Local.TH", "mkThing ''Foo"]
    , found "a qualified name" ["Local.TH"] ["import qualified Local.TH as TH", "x = $(TH.mkThing 1)"]
    , found "a bare inline splice" ["Local.TH"] ["import Local.TH", "x = f $mkThing"]
    , found "a typed splice" ["Local.TH"] ["import Local.TH", "x = $$(mkThing)"]
    , found "a splice over several lines" ["Local.TH"] ["import Local.TH", "x = $( do", "  let a = 1", "  mkThing a)"]
    , found "an expression with a binding inside" ["Local.TH"] ["import Local.TH", "concat <$> mapM go [''A] where", "  go n = mkThing n"]
    , found "a quasi-quoter" ["Local.TH"] ["import Local.TH", "x = [mkThing|a \"b|]"]
    , found "a re-export" ["Local.Reexport"] ["import Local.Reexport", "mkThing ''Foo"]
    , found "a listed local name" ["Local.Types"] ["import Local.Types (bar)", "import Local.TH", "x = $(lift bar)"]
    , found "a constructor whose type is imported elsewhere" ["Local.Types"] ["import Other (Foo)", "import Local.Types", "x = $(lift (Foo 1))"]
    , found "an operator" ["Local.TH"] ["import Local.TH", "x = $(a <+> b)"]
    , found "Prelude names" [] ["import Local.TH", "import Lib (stringE)", "x = $(stringE $ concat [\"a\"])"]
    , found "an annotation" ["Local.Types"] ["import Local.Types", "{-# ANN x (Foo 1) #-}", "x = 1"]
    , found "an annotation between imports" ["Local.TH"] ["{-# ANN module \"HLint: ignore\" #-}", "import Local.TH", "mkThing"]
    , found "what an own module imports" ["Helper", "Local.Types"] ["import Helper", "helper ''Foo"]
    , found "a name that a local splice may define" ["Local.Generated"] ["import Local.Generated", "x = $(made)"]
    , found "both sides of a condition" ["Local.TH", "Local.Types"] ["#if A", "import Local.TH", "#else", "import Local.Types", "#endif", "x = $(mkThing bar)"]
    , unclear "an indented body" ["  import Local.TH", "  mkThing"]
    , unclear "a macro" ["#define SPLICE mkThing", "import Local.TH", "SPLICE"]
    , unclear "a preprocessor" ["{-# OPTIONS_GHC -F -pgmF foo #-}", "import Local.TH"]
    , unclear "an unfinished comment" ["{- $(mkThing)"]
    , testCase "a header over several lines" $
        analyse "module Own\n  ( x\n  , Foo (..)\n) where\n\nimport Local.TH\nmkThing\n" @?= Just ["Local.TH"]
    ]
  where
    found label expected body = testCase label (run body @?= Just expected)
    unclear label body = testCase label (run body @?= Nothing)
    run body = analyse (unlines ("module Own where" : body))
    analyse text =
      Set.toList
        <$> splicedModules
          (Map.fromList [("Own", source True text), ("Helper", source False helper)])
          (Map.fromList [(name, source False (unlines body)) | (name, body) <- others])
    source splices text =
      SourceModule
        { sourcePath = "Own.hs"
        , sourceBytes = Char8.pack text
        , sourceExtensions = ["TemplateHaskell", "QuasiQuotes"]
        , sourceSplices = splices
        }
    helper = "module Helper (helper) where\nimport Local.Types\nimport Text.Printf\nhelper = bar\n"
    others =
      [ ("Local.TH", ["module Local.TH where", "import Local.Types", "mkThing, other :: Int -> Q Exp", "mkThing = undefined", "a <+> b = a"])
      , ("Local.Types", ["module Local.Types where", "import Control.Lens", "data Foo = Foo Int", "bar = 1", "makeLenses ''Foo"])
      , ("Local.Reexport", ["module Local.Reexport (module Local.TH) where", "import Local.TH"])
      , ("Local.Generated", ["module Local.Generated where", "import Local.TH", "mkThing ''Foo"])
      ]
