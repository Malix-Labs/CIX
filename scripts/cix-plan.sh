# shellcheck shell=bash
PATHS_JSON="null"
SYSTEMS_CSV=""
TARGET="."

while [ "$#" -gt 0 ]; do
	case "$1" in
	--paths)
		PATHS_JSON="$2"
		shift 2
		;;
	--systems)
		SYSTEMS_CSV="$2"
		shift 2
		;;
	--)
		shift
		if [ "$#" -gt 0 ]; then
			TARGET="$1"
			shift
		fi
		;;
	*)
		TARGET="$1"
		shift
		;;
	esac
done

if [ -d "$TARGET" ]; then
	FLAKE_REF="path:$(realpath "$TARGET")"
else
	FLAKE_REF="$TARGET"
fi

export CIX_FLAKE_REF="$FLAKE_REF"
export CIX_PATHS_JSON="$PATHS_JSON"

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

if [ -n "$SYSTEMS_CSV" ]; then
	jq -cn --argjson detected "$RAW_SYSTEMS" --arg csv "$SYSTEMS_CSV" '
    ($csv | split(",") | map(gsub("^\\s+|\\s+$"; "")) | map(select(length > 0))) as $allowed
    | $detected | map(select(. as $s | $allowed | index($s))) | sort
  '
else
	printf '%s\n' "$RAW_SYSTEMS" | jq -c 'sort'
fi
