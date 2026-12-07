CIX_ALLOW_SYSTEMS=1 cix_parse_args "$@"

if [ -d "$CIX_TARGET" ]; then
	CIX_FLAKE_REF="path:$(realpath "$CIX_TARGET")"
else
	CIX_FLAKE_REF="$CIX_TARGET"
fi
export CIX_FLAKE_REF

RAW_SYSTEMS=$(nix eval --impure --json --file "$CIX_PLAN_NIX")

if [ -n "$CIX_SYSTEMS_CSV" ]; then
	jq -cn --argjson detected "$RAW_SYSTEMS" --arg csv "$CIX_SYSTEMS_CSV" '
    ($csv | split(",") | map(gsub("^\\s+|\\s+$"; "")) | map(select(length > 0))) as $allowed
    | $detected | map(select(. as $s | $allowed | index($s))) | sort
  '
else
	printf '%s\n' "$RAW_SYSTEMS" | jq -c 'sort'
fi
