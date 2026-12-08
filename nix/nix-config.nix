let
  f = import (builtins.getEnv "CIX_FLAKE_NIX");
  c = f.nixConfig or { };
  toList =
    v:
    if builtins.isList v then
      v
    else
      builtins.filter (x: builtins.isString x && x != "") (builtins.split "[[:space:]]+" v);
  attrs = toList (builtins.getEnv "CIX_NIX_CONFIG_ATTRS");
in
builtins.concatStringsSep " " (builtins.concatLists (map (a: toList (c.${a} or [ ])) attrs))
