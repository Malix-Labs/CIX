let
  res = import (builtins.getEnv "CIX_SELECT_NIX") {
    flakeOutputs = (builtins.getFlake (builtins.getEnv "CIX_FLAKE_REF")).outputs;
  };
  sysOf = drv: drv.system or drv.stdenv.hostPlatform.system or null;
in
res.lib.unique (res.lib.filter (s: s != null) (map sysOf (res.lib.attrValues res.drvs)))
