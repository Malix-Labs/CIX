{
  nixpkgsPath,
  flakeSchemasPath,
  schemasEvaluatorPath,
  flakeOutputs,
  system ? null,
  pathsJson ? "",
}:
let
  nixpkgs = builtins.getFlake "path:${nixpkgsPath}";
  inherit (nixpkgs) lib;
  flake-schemas = builtins.getFlake "path:${flakeSchemasPath}";
  evalLib = import "${schemasEvaluatorPath}/lib" {
    inherit nixpkgs flake-schemas;
  };
  rawPaths = if pathsJson == "" || pathsJson == "null" then null else builtins.fromJSON pathsJson;
  paths =
    if rawPaths == null then
      null
    else
      map (p: if lib.isString p then lib.splitString "." p else p) rawPaths;
in
evalLib.select {
  safe = false;
  inherit system paths;
} flakeOutputs
