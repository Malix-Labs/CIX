let
  nixpkgs = builtins.getFlake ("path:" + builtins.getEnv "CIX_NIXPKGS_PATH");
  inherit (nixpkgs) lib;
  drvs = import (builtins.getEnv "CIX_SELECT_NIX") {
    nixpkgsPath = builtins.getEnv "CIX_NIXPKGS_PATH";
    flakeSchemasPath = builtins.getEnv "CIX_FLAKE_SCHEMAS_PATH";
    schemasEvaluatorPath = builtins.getEnv "CIX_SCHEMAS_EVALUATOR_PATH";
    flakeOutputs = (builtins.getFlake (builtins.getEnv "CIX_FLAKE_REF")).outputs;
    system = null;
    pathsJson = builtins.getEnv "CIX_PATHS_JSON";
  };
  sysOf = drv: drv.system or drv.stdenv.hostPlatform.system or null;
in
lib.unique (lib.filter (s: s != null) (map sysOf (lib.attrValues drvs)))
