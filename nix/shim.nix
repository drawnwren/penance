# Lower a project by running the committed planner inside the evaluator. The
# planner asks for `.cabal` and Haskell files as it needs them.
{
  lib,
  plannerWasm ? ./planner.wasm,
}:

{
  # Project root, and the text of its penance.lock.
  src,
  lockText,
}:

assert lib.assertMsg (builtins ? wasm) ''
  penanceProject needs Determinate Nix with the `wasm-builtin` experimental feature:
    extra-experimental-features = wasm-builtin
'';
let
  readSource =
    path:
    let
      file = src + "/${path}";
    in
    if builtins.pathExists file then
      "+" + builtins.unsafeDiscardStringContext (builtins.readFile file)
    else
      "";
  result = builtins.fromJSON (
    builtins.wasm { path = plannerWasm; } {
      lock = lockText;
      inherit readSource;
    }
  );
in
{
  # Why the lock does not fit the project, if it does not.
  error = result.error or null;
  project = result.project or (throw "penanceProject: ${result.error}");
}
