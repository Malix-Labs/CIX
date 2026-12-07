# shellcheck shell=bash
SYSTEM=""
PATHS_JSON="null"
DRY_RUN="false"
TARGET="."

while [ "$#" -gt 0 ]; do
	case "$1" in
	--system)
		SYSTEM="$2"
		shift 2
		;;
	--paths)
		PATHS_JSON="$2"
		shift 2
		;;
	--dry-run)
		DRY_RUN="true"
		shift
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

if [ -z "$SYSTEM" ]; then
	SYSTEM=$(nix config show system)
fi

export CIX_SYSTEM="$SYSTEM"
export CIX_PATHS_JSON="$PATHS_JSON"

SELECT_EXPR='flake:
  import (builtins.getEnv "CIX_SELECT_NIX") {
    nixpkgsPath = builtins.getEnv "CIX_NIXPKGS_PATH";
    flakeSchemasPath = builtins.getEnv "CIX_FLAKE_SCHEMAS_PATH";
    schemasEvaluatorPath = builtins.getEnv "CIX_SCHEMAS_EVALUATOR_PATH";
    flakeOutputs = flake.outputs;
    system = builtins.getEnv "CIX_SYSTEM";
    pathsJson = builtins.getEnv "CIX_PATHS_JSON";
  }'

EXTRA_ARGS=()
if [ "$DRY_RUN" = "true" ]; then
	EXTRA_ARGS+=(--dry-run)
fi

nix-fast-build \
	--flake "$TARGET" \
	--select "$SELECT_EXPR" \
	--impure \
	--skip-cached \
	--no-nom \
	--debug \
	--eval-workers 2 \
	--option show-trace true \
	--option accept-flake-config true \
	"${EXTRA_ARGS[@]}"
