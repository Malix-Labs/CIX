CIX_ALLOW_SYSTEM=1 CIX_ALLOW_DRY_RUN=1 cix_parse_args "$@"

if [ -z "$CIX_SYSTEM" ]; then
	CIX_SYSTEM=$(nix config show system)
	export CIX_SYSTEM
fi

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
if [ "$CIX_DRY_RUN" = "true" ]; then
	EXTRA_ARGS+=(--dry-run)
fi

nix-fast-build \
	--flake "$CIX_TARGET" \
	--select "$SELECT_EXPR" \
	--impure \
	--skip-cached \
	--no-nom \
	--debug \
	--eval-workers 2 \
	--option show-trace true \
	--option accept-flake-config true \
	"${EXTRA_ARGS[@]}"
