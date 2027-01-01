module NotePlugin (plugin) where

import GHC.Plugins

-- | Replaces the string `without the plugin`, so that a program shows whether
-- this ran.
plugin :: Plugin
plugin =
  defaultPlugin
    { installCoreToDos = \_ passes -> pure (CoreDoPluginPass "note" (bindsOnlyPass (pure . map binding)) : passes)
    , pluginRecompile = purePlugin
    }

binding :: CoreBind -> CoreBind
binding (NonRec name value) = NonRec name (expression value)
binding (Rec bindings) = Rec [(name, expression value) | (name, value) <- bindings]

expression :: CoreExpr -> CoreExpr
expression whole =
  case whole of
    Lit literal | literal == mkLitString "without the plugin" -> Lit (mkLitString "with the plugin")
    App function argument -> App (expression function) (expression argument)
    Lam name body -> Lam name (expression body)
    Let bound body -> Let (binding bound) (expression body)
    Case scrutinee name result alternatives ->
      Case (expression scrutinee) name result [Alt constructor names (expression body) | Alt constructor names body <- alternatives]
    Cast body coercion -> Cast (expression body) coercion
    Tick tick body -> Tick tick (expression body)
    _ -> whole
