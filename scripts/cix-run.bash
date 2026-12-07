CIX_ALLOW_SYSTEM=1 CIX_ALLOW_DRY_RUN=1 cix_parse_args "$@"

if [ -z "$CIX_SYSTEM" ]; then
	CIX_SYSTEM=$(nix config show system)
	export CIX_SYSTEM
fi

EXTRA_ARGS=()
if [ "$CIX_DRY_RUN" = "true" ]; then
	EXTRA_ARGS+=(--dry-run)
fi

nix-fast-build \
	--flake "$CIX_TARGET" \
	--select "flake: ($(cat "$CIX_RUN_NIX")) flake" \
	--impure \
	--skip-cached \
	--no-nom \
	--debug \
	--eval-workers 2 \
	--option show-trace true \
	--option accept-flake-config true \
	"${EXTRA_ARGS[@]}"
