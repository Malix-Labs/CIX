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

attrs=$(grep -oE 'Failed attributes: .+' "$clean" | tail -n 1 || true)
if [ -z "$attrs" ]; then
	attrs=$(grep -oE "Cannot build '/nix/store/[^']+'" "$clean" | tail -n 1 || true)
fi

hooks=$(grep -oE 'hook id: [A-Za-z0-9._-]+' "$clean" | sed 's/hook id: //' | sort -u | paste -sd, - || true)
errline=$(grep -oE 'The .+ input is [0-9]+ days old' "$clean" | tail -n 1 || true)
if [ -z "$errline" ]; then
	errline=$(grep -E '^[[:space:]]*error: |ERROR:' "$clean" | tail -n 1 | sed 's/^[[:space:]]*//' || true)
fi

summary=""
if [ -n "$hooks" ]; then
	summary="Failed hook(s): ${hooks}"
fi
if [ -n "$attrs" ]; then
	summary="${summary:+${summary} | }${attrs}"
fi
if [ -n "$errline" ]; then
	summary="${summary:+${summary} | }${errline}"
fi
if [ -z "$summary" ]; then
	summary="Command exited with code ${rc}"
fi

# Escape workflow command special characters.
esc_summary="${summary//%/%25}"
esc_summary="${esc_summary//$'\r'/%0D}"
esc_summary="${esc_summary//$'\n'/%0A}"

echo "::error title=${title}::${esc_summary}"

if [ -n "${GITHUB_STEP_SUMMARY:-}" ]; then
	{
		echo "### ${title} failed (exit ${rc})"
		echo ""
		echo "- **Summary**: ${summary}"
		echo ""
		echo '```text'
		tail -n 60 "$clean"
		echo '```'
	} >>"$GITHUB_STEP_SUMMARY"
fi

exit "$rc"
