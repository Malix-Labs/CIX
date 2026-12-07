CIX_ALLOW_SYSTEMS=1 cix_parse_args "$@"

if [ -d "$CIX_TARGET" ]; then
	CIX_FLAKE_REF="path:$(realpath "$CIX_TARGET")"
else
	CIX_FLAKE_REF="$CIX_TARGET"
fi
export CIX_FLAKE_REF

RAW_SYSTEMS=$(
	nix eval --impure --json --expr '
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
  '
)

if [ -n "$CIX_SYSTEMS_CSV" ]; then
	jq -cn --argjson detected "$RAW_SYSTEMS" --arg csv "$CIX_SYSTEMS_CSV" '
    ($csv | split(",") | map(gsub("^\\s+|\\s+$"; "")) | map(select(length > 0))) as $allowed
    | $detected | map(select(. as $s | $allowed | index($s))) | sort
  '
else
	printf '%s\n' "$RAW_SYSTEMS" | jq -c 'sort'
fi
