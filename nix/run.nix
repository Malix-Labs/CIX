flake:
import (builtins.getEnv "CIX_SELECT_NIX") {
  nixpkgsPath = builtins.getEnv "CIX_NIXPKGS_PATH";
  flakeSchemasPath = builtins.getEnv "CIX_FLAKE_SCHEMAS_PATH";
  schemasEvaluatorPath = builtins.getEnv "CIX_SCHEMAS_EVALUATOR_PATH";
  flakeOutputs = flake.outputs;
  system = builtins.getEnv "CIX_SYSTEM";
  pathsJson = builtins.getEnv "CIX_PATHS_JSON";
}
