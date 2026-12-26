#!/usr/bin/env bash
set -euo pipefail

title="${1:?usage: run-with-summary.sh <title> <cmd> [args...]}"
shift

log=$(mktemp)
trap 'rm -f "$log"' EXIT

set +e
"$@" 2>&1 | tee "$log"
rc=${PIPESTATUS[0]}
set -e

if [ "$rc" -eq 0 ]; then
	exit 0
fi

# Strip ANSI escape codes for readable annotations and summaries.
clean=$(mktemp)
trap 'rm -f "$log" "$clean"' EXIT
sed -r 's/\x1B\[[0-9;]*[mK]//g' "$log" >"$clean"

# Helper: deduplicate lines while preserving first-seen (chronological) order.
dedupe() {
	awk '!seen[$0]++'
}

attrs=$(grep -oE 'Failed attributes: .+' "$clean" | dedupe || true)
hooks=$(grep -oE 'hook id: [A-Za-z0-9._-]+' "$clean" | sed 's/hook id: //' | sort -u | paste -sd, - || true)

# Separate actionable root-cause errors from cascading Nix wrapper/chain lines.
wrapper_re="Cannot build '/nix/store/|builder for '/nix/store/.* failed|dependencies of derivation .* failed"

root_errors=$(
	{
		grep -oE 'The .+ input is [0-9]+ days old' "$clean" || true
		grep -E '^[[:space:]]*(error:|ERROR:)' "$clean" | sed 's/^[[:space:]]*//' | grep -vE "$wrapper_re" || true
	} | dedupe || true
)

chain_errors=$(
	{
		grep -oE "Cannot build '/nix/store/[^']+'" "$clean" || true
		grep -E '^[[:space:]]*error: ' "$clean" | sed 's/^[[:space:]]*//' | grep -E "$wrapper_re" || true
	} | dedupe || true
)

# Emit GitHub Actions workflow command with escaping.
emit_error() {
	local msg="$1"
	msg="${msg//%/%25}"
	msg="${msg//$'\r'/%0D}"
	msg="${msg//$'\n'/%0A}"
	echo "::error title=${title}::${msg}"
}

# Emit up to 5 annotations (staying well under GitHub's 10/step limit),
# prioritizing hooks, attributes, and root-cause errors over wrappers.
emitted=0
max_annotations=5

if [ -n "$hooks" ] && [ "$emitted" -lt "$max_annotations" ]; then
	emit_error "Failed hook(s): ${hooks}"
	emitted=$((emitted + 1))
fi

if [ -n "$attrs" ]; then
	while IFS= read -r line; do
		[ -z "$line" ] && continue
		[ "$emitted" -ge "$max_annotations" ] && break
		emit_error "$line"
		emitted=$((emitted + 1))
	done <<<"$attrs"
fi

if [ -n "$root_errors" ]; then
	while IFS= read -r line; do
		[ -z "$line" ] && continue
		[ "$emitted" -ge "$max_annotations" ] && break
		emit_error "$line"
		emitted=$((emitted + 1))
	done <<<"$root_errors"
fi

if [ "$emitted" -eq 0 ] && [ -n "$chain_errors" ]; then
	while IFS= read -r line; do
		[ -z "$line" ] && continue
		[ "$emitted" -ge "$max_annotations" ] && break
		emit_error "$line"
		emitted=$((emitted + 1))
	done <<<"$chain_errors"
fi

if [ "$emitted" -eq 0 ]; then
	emit_error "Command exited with code ${rc}"
fi

if [ -n "${GITHUB_STEP_SUMMARY:-}" ]; then
	{
		echo "### ${title} failed (exit ${rc})"
		echo ""

		has_details=0

		if [ -n "$hooks" ]; then
			echo "- **Failed hook(s)**: ${hooks}"
			has_details=1
		fi

		if [ -n "$attrs" ]; then
			attr_count=$(printf '%s\n' "$attrs" | wc -l)
			if [ "$attr_count" -eq 1 ]; then
				echo "- **${attrs%%: *}**: ${attrs#*: }"
			else
				echo "- **Failed attributes**:"
				while IFS= read -r line; do
					[ -z "$line" ] && continue
					echo "  - ${line#Failed attributes: }"
				done <<<"$attrs"
			fi
			has_details=1
		fi

		if [ -n "$root_errors" ]; then
			echo "- **Errors**:"
			while IFS= read -r line; do
				[ -z "$line" ] && continue
				echo "  - ${line}"
			done <<<"$root_errors"
			has_details=1
		fi

		if [ -n "$chain_errors" ]; then
			echo "- **Cascading / derivation failures**:"
			while IFS= read -r line; do
				[ -z "$line" ] && continue
				echo "  - ${line}"
			done <<<"$chain_errors"
			has_details=1
		fi

		if [ "$has_details" -eq 0 ]; then
			echo "- **Summary**: Command exited with code ${rc}"
		fi

		echo ""
		echo "<details>"
		echo "<summary>Last 60 lines of output</summary>"
		echo ""
		echo '```text'
		tail -n 60 "$clean"
		echo '```'
		echo ""
		echo "</details>"
	} >>"$GITHUB_STEP_SUMMARY"
fi

exit "$rc"
