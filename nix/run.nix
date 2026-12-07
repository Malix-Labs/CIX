flake:
(import (builtins.getEnv "CIX_SELECT_NIX") {
  flakeOutputs = flake.outputs;
  system = builtins.getEnv "CIX_SYSTEM";
}).drvs
