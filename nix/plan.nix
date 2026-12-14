import (builtins.getEnv "CIX_SELECT_NIX") {
  flakeOutputs = (builtins.getFlake (builtins.getEnv "CIX_FLAKE_REF")).outputs;
  mode = "systems";
}
