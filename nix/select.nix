{
  flakeOutputs,
  system ? null,
  mode ? "select",
}:
let
  nixpkgs = builtins.getFlake ("path:" + builtins.getEnv "CIX_NIXPKGS_PATH");
  inherit (nixpkgs) lib;
  flake-schemas = builtins.getFlake ("path:" + builtins.getEnv "CIX_FLAKE_SCHEMAS_PATH");
  evalLib = import (builtins.getEnv "CIX_SCHEMAS_EVALUATOR_PATH" + "/lib") {
    inherit nixpkgs flake-schemas;
  };
  pathsEnv = builtins.getEnv "CIX_PATHS_JSON";
  rawPaths = if pathsEnv == "" || pathsEnv == "null" then null else lib.fromJSON pathsEnv;
  paths =
    if rawPaths == null then
      null
    else
      map (p: if lib.isString p then lib.splitString "." p else p) rawPaths;
in
if mode == "inventory" then
  {
    inherit lib paths;
    inv = (evalLib.flake { targetFlake = flakeOutputs; }).inventory { safe = false; };
  }
else
  evalLib.select {
    safe = false;
    inherit system paths;
  } flakeOutputs
