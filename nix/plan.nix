let
  res = import (builtins.getEnv "CIX_SELECT_NIX") {
    flakeOutputs = (builtins.getFlake (builtins.getEnv "CIX_FLAKE_REF")).outputs;
    mode = "inventory";
  };
  inherit (res) lib inv paths;

  knownSystems = [
    "x86_64-linux"
    "aarch64-linux"
    "x86_64-darwin"
    "aarch64-darwin"
    "i686-linux"
    "riscv64-linux"
  ];

  pathMatches =
    currPath:
    if paths == null then
      true
    else
      lib.any (
        req:
        let
          len = lib.min (lib.length currPath) (lib.length req);
        in
        lib.take len currPath == lib.take len req
      ) paths;

  hasContent =
    node:
    (node ? derivationAttrPath)
    || (node ? forSystems && lib.isList node.forSystems && node.forSystems != [ ])
    || (node ? children && lib.isAttrs node.children && node.children != { });

  collect =
    currPath: node:
    if !(pathMatches currPath) || !(lib.isAttrs node) then
      [ ]
    else
      let
        fromForSystems = if node ? forSystems && lib.isList node.forSystems then node.forSystems else [ ];
        children = if node ? children && lib.isAttrs node.children then node.children else { };
        childNames = lib.attrNames children;
        fromChildSystems = lib.filter (
          n: lib.elem n knownSystems && pathMatches (currPath ++ [ n ]) && hasContent children.${n}
        ) childNames;
        fromChildren = lib.concatMap (
          n: if lib.elem n knownSystems then [ ] else collect (currPath ++ [ n ]) children.${n}
        ) childNames;
      in
      fromForSystems ++ fromChildSystems ++ fromChildren;
in
lib.unique (lib.concatMap (k: collect [ k ] inv.${k}) (lib.attrNames inv))
