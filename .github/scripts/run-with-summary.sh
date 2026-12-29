#!/usr/bin/env bash
set -euo pipefail

title="${1:?usage: run-with-summary.sh <title> <cmd> [args...]}"
shift

tmpdir=$(mktemp -d)
trap 'rm -rf "$tmpdir"' EXIT

log="${tmpdir}/raw.log"
clean="${tmpdir}/clean.log"
drv_logs="${tmpdir}/drv.log"
detail_log="${tmpdir}/detail.log"

set +e
"$@" 2>&1 | tee "$log"
rc=${PIPESTATUS[0]}
set -e

if [ "$rc" -eq 0 ]; then
	exit 0
fi

# Strip ANSI escape sequences and trailing carriage returns (POSIX awk for Linux + macOS).
awk '{ gsub(/\033\[[0-9;?]*[ -\057]*[@-~]/, ""); sub(/\r$/, ""); print }' "$log" >"$clean"

# Helper: extract short derivation name from a /nix/store/<hash>-<name>.drv path.
# Extract Nix `Last N log lines:` (`> ...`) blocks cleanly without `copying path` noise.
awk '
function drv_name(line,    s) {
	if (match(line, /\/nix\/store\/[^'\''" ]+\.drv/)) {
		s = substr(line, RSTART, RLENGTH)
		sub(/^\/nix\/store\/[^-]+-/, "", s)
		sub(/\.drv$/, "", s)
		return s
	}
	return ""
}
{
	if ($0 ~ /Cannot build '\''\/nix\/store\// || $0 ~ /builder for '\''\/nix\/store\/.* failed/) {
		n = drv_name($0)
		if (n != "") cur_drv = n
	}
	if ($0 ~ /^[[:space:]]*Last [0-9]+ log lines:[[:space:]]*$/) {
		in_log = 1
		block_count++
		block_drv[block_count] = cur_drv
		next
	}
	if (in_log) {
		if ($0 ~ /^[[:space:]]*>/) {
			line = $0
			sub(/^[[:space:]]*>[[:space:]]?/, "", line)
			block_lines[block_count] = (block_lines[block_count] == "" ? line : block_lines[block_count] "\n" line)
			next
		}
		in_log = 0
	}
}
END {
	for (i = 1; i <= block_count; i++) {
		if (block_lines[i] == "") continue
		if (block_count > 1 && block_drv[i] != "") {
			if (i > 1) print ""
			print "=== " block_drv[i] " ==="
		}
		print block_lines[i]
	}
}
' "$clean" >"$drv_logs"

# Extract failing targets: nix flake check (`❌ <attr>`) and nix-fast-build (`Failed attributes: ...`).
# Ignore raw store `.drv` paths printed by `nix run` / `nix build` (`❌ /nix/store/...-name.drv^out`),
# which are already tracked via derivation extraction below.
targets=$(awk '
function trim(s) { gsub(/^[[:space:]]+|[[:space:]]+$/, "", s); return s }
{
	if ($0 ~ /^[[:space:]]*❌[[:space:]]+/) {
		t = $0
		sub(/^[[:space:]]*❌[[:space:]]+/, "", t)
		t = trim(t)
		if (t ~ /^\/nix\/store\/.*\.drv(\^.*)?$/) next
		if (t != "" && !seen[t]++) print t
	}
	if (match($0, /Failed attributes:[[:space:]]+.+/)) {
		rest = substr($0, RSTART, RLENGTH)
		sub(/^Failed attributes:[[:space:]]+/, "", rest)
		n = split(rest, parts, /,[[:space:]]*/)
		for (i = 1; i <= n; i++) {
			t = trim(parts[i])
			if (t != "" && !seen[t]++) print t
		}
	}
}
' "$clean")

# Extract failing derivations, separating leaf build failures from cascading dependents.
# Handles both classic Nix (`dependencies of derivation ... failed`) and Determinate Nix
# two-line blocks (`Cannot build '...drv'.` followed by `Reason: N dependency/dependencies failed.`).
# Deduplicates by full store path so `Cannot build` lines are never repeated.
drv_info=$(awk '
function short_name(p,    s) {
	s = p
	sub(/^\/nix\/store\/[^-]+-/, "", s)
	sub(/\.drv$/, "", s)
	return s
}
function flush_pending() {
	if (pending_path == "") return
	if (pending_is_dep) {
		if (!seen_dep[pending_path]++) {
			dep_order[++dep_n] = short_name(pending_path)
		}
	} else {
		if (!seen_leaf[pending_path]++) {
			leaf_order[++leaf_n] = short_name(pending_path)
		}
	}
	pending_path = ""
	pending_is_dep = 0
}
{
	if (pending_path != "" && $0 ~ /^[[:space:]]*Reason:[[:space:]]+/) {
		if ($0 ~ /dependenc(y|ies) failed/) {
			pending_is_dep = 1
		}
		flush_pending()
		next
	}
	if ($0 ~ /dependencies of derivation/) {
		flush_pending()
		if (match($0, /\/nix\/store\/[^'\''" ]+\.drv/)) {
			p = substr($0, RSTART, RLENGTH)
			if (!seen_dep[p]++) dep_order[++dep_n] = short_name(p)
		}
		next
	}
	if ($0 ~ /Cannot build '\''\/nix\/store\// || $0 ~ /builder for '\''\/nix\/store\/.* failed/) {
		flush_pending()
		if (match($0, /\/nix\/store\/[^'\''" ]+\.drv/)) {
			pending_path = substr($0, RSTART, RLENGTH)
			pending_is_dep = 0
		}
		next
	}
	if (pending_path != "" && $0 !~ /^[[:space:]]/) {
		flush_pending()
	}
}
END {
	flush_pending()
	for (i = 1; i <= leaf_n; i++) print "LEAF\t" leaf_order[i]
	for (i = 1; i <= dep_n; i++) print "DEP\t" dep_order[i]
}
' "$clean")

leaf_drvs=$(printf '%s\n' "$drv_info" | awk -F '\t' '$1 == "LEAF" { print $2 }')
dep_drvs=$(printf '%s\n' "$drv_info" | awk -F '\t' '$1 == "DEP" { print $2 }')

build_reason=$(awk '
{
	if ($0 ~ /^[[:space:]]*Reason:[[:space:]]+/) {
		r = $0
		sub(/^[[:space:]]*Reason:[[:space:]]+/, "", r)
		sub(/\.[[:space:]]*$/, "", r)
		if (r ~ /dependenc(y|ies) failed/) next
		print r
		exit
	}
}
' "$clean")

# Extract generic pre-commit / prek failed hooks (`<hook_id>\t<detail>`), with no tool-specific strings.
hook_src="$clean"
if [ -s "$drv_logs" ]; then
	hook_src="$drv_logs"
fi

hooks=$(awk '
function trim(s) { gsub(/^[[:space:]]+|[[:space:]]+$/, "", s); return s }
function flush_hook(    d) {
	if (cur == "") return
	d = (diag != "" ? diag : (meta != "" ? meta : first_line))
	if (!(cur in seen)) {
		order[++count] = cur
		seen[cur] = d
	} else if (seen[cur] == "" && d != "") {
		seen[cur] = d
	}
	cur = ""; diag = ""; meta = ""; first_line = ""
}
{
	if ($0 ~ /^[[:space:]]*-[[:space:]]*hook id:[[:space:]]*[A-Za-z0-9._-]+/) {
		flush_hook()
		h = $0
		sub(/^[[:space:]]*-[[:space:]]*hook id:[[:space:]]*/, "", h)
		sub(/[[:space:]].*$/, "", h)
		cur = h
		next
	}
	if (cur == "") next

	# End of hook block on non-indented status/phase/header lines.
	if ($0 ~ /^[A-Za-z0-9._-]+\.\.\./ || $0 ~ /^(=== |Running phase:|For full logs, run:|warning:|error:)/) {
		flush_hook()
		next
	}

	t = trim($0)
	if (t == "" || t ~ /^-[[:space:]]*(exit code|duration):/) next
	if (t ~ /^-[[:space:]]*files were modified by this hook/) {
		meta = "files were modified by this hook"
		next
	}
	if (t ~ /^>>+[[:space:]]/) next

	if (t ~ /^>[[:space:]]+[^>]/) {
		sub(/^>[[:space:]]+/, "", t)
		if (diag == "") diag = t
	} else if (diag == "" && (t ~ /(error:|ERROR:|Error:|error\[|FAIL|AssertionError|panic:|\[[EW][0-9]+|:[0-9]+(:[0-9]+)?:)/)) {
		diag = t
	}
	if (first_line == "") first_line = t
}
END {
	flush_hook()
	for (i = 1; i <= count; i++) {
		h = order[i]
		print h "\t" seen[h]
	}
}
' "$hook_src")

# Extract Nix root-cause errors outside `> ` derivation log blocks.
# Skips bare `error:` trace headers, generic Nix build wrappers, and nix-fast-build process-exit wrappers.
nix_errors=$(awk '
function trim(s) { gsub(/^[[:space:]]+|[[:space:]]+$/, "", s); return s }
{
	if ($0 ~ /^[[:space:]]*Last [0-9]+ log lines:[[:space:]]*$/) { in_log = 1; next }
	if (in_log) {
		if ($0 ~ /^[[:space:]]*>/) next
		in_log = 0
	}
	if ($0 ~ /^[[:space:]]*(error:|ERROR:)[[:space:]]*[^[:space:]]/) {
		if ($0 ~ /Cannot build '\''\/nix\/store\// || $0 ~ /builder for '\''\/nix\/store\/.* failed/ || $0 ~ /dependencies of derivation .* failed/) next
		if ($0 ~ /^ERROR:nix_fast_build:.*exited with [0-9]+/) next
		e = trim($0)
		if (e != "" && !seen[e]++) print e
	}
}
' "$clean")

# If no hooks and no Nix eval/CLI errors matched, look for generic diagnostics inside derivation logs.
log_errors=""
if [ -z "$hooks" ] && [ -z "$nix_errors" ] && [ -s "$drv_logs" ]; then
	log_errors=$(awk '
	function trim(s) { gsub(/^[[:space:]]+|[[:space:]]+$/, "", s); return s }
	{
		t = trim($0)
		if (t == "" || t ~ /^=== /) next
		if (t ~ /^(error:|ERROR:|Error:|error\[|FAIL:|FAILED|AssertionError|panic:)/ || t ~ /:[0-9]+(:[0-9]+)?:[[:space:]]*(error|ERROR|Error)/ || t ~ /\[[EW][0-9]+\]/) {
			if (!seen[t]++) {
				print t
				if (++n >= 5) exit
			}
		}
	}
	' "$drv_logs")
fi

# Combine root errors (nix_errors + fallback log_errors).
errors="$nix_errors"
if [ -n "$log_errors" ]; then
	errors="${errors:+${errors}$'\n'}${log_errors}"
fi

# Helper: count non-empty lines in a string.
line_count() {
	if [ -z "$1" ]; then
		echo 0
	else
		printf '%s\n' "$1" | wc -l | tr -d ' '
	fi
}

target_count=$(line_count "$targets")
leaf_count=$(line_count "$leaf_drvs")
hook_count=$(line_count "$hooks")
error_count=$(line_count "$errors")

# Build concise annotation title (include single failing target/derivation when unambiguous).
ann_title="$title"
if [ "$target_count" -eq 1 ]; then
	ann_title="${title} — ${targets}"
elif [ "$target_count" -eq 0 ] && [ "$leaf_count" -eq 1 ]; then
	ann_title="${title} — ${leaf_drvs}"
fi

emit_error() {
	local t="$1"
	local msg="$2"
	t="${t//%/%25}"
	t="${t//$'\r'/%0D}"
	t="${t//$'\n'/%0A}"
	t="${t//:/%3A}"
	t="${t//,/%2C}"
	msg="${msg//%/%25}"
	msg="${msg//$'\r'/%0D}"
	msg="${msg//$'\n'/%0A}"
	echo "::error title=${t}::${msg}"
}

# Emit up to 5 combined annotations (1 per failure, staying well under GitHub's 10/step limit).
emitted=0
max_annotations=5

if [ "$target_count" -gt 1 ]; then
	joined_targets=$(printf '%s\n' "$targets" | paste -sd, - | sed 's/,/, /g')
	emit_error "$ann_title" "Failed targets: ${joined_targets}"
	emitted=$((emitted + 1))
fi

if [ -n "$hooks" ]; then
	while IFS=$'\t' read -r h detail; do
		[ -z "$h" ] && continue
		[ "$emitted" -ge "$max_annotations" ] && break
		if [ -n "$detail" ]; then
			emit_error "$ann_title" "${h}: ${detail}"
		else
			emit_error "$ann_title" "Failed hook: ${h}"
		fi
		emitted=$((emitted + 1))
	done <<<"$hooks"
fi

if [ -n "$errors" ]; then
	while IFS= read -r line; do
		[ -z "$line" ] && continue
		[ "$emitted" -ge "$max_annotations" ] && break
		emit_error "$ann_title" "$line"
		emitted=$((emitted + 1))
	done <<<"$errors"
fi

if [ "$emitted" -eq 0 ]; then
	if [ "$target_count" -eq 1 ] || [ "$leaf_count" -eq 1 ]; then
		emit_error "$ann_title" "${build_reason:-Command exited with code ${rc}}"
	elif [ "$leaf_count" -gt 1 ]; then
		joined_leaves=$(printf '%s\n' "$leaf_drvs" | paste -sd, - | sed 's/,/, /g')
		emit_error "$ann_title" "Failed derivations: ${joined_leaves}"
	else
		emit_error "$ann_title" "Command exited with code ${rc}"
	fi
fi

# Build clean collapsible detail log (prefer Nix `> ` failure logs over noisy full stdout).
if [ -s "$drv_logs" ]; then
	tail -n 100 "$drv_logs" >"$detail_log"
else
	awk '
	/^(copying path '\''\/nix\/store\/|unpacking '\''.*'\'' into the tarball cache\.\.\.|warning: ignoring untrusted flake configuration setting|Pass '\''--accept-flake-config'\'' to trust it)/ { next }
	{ print }
	' "$clean" | tail -n 60 >"$detail_log"
	if [ ! -s "$detail_log" ]; then
		tail -n 60 "$clean" >"$detail_log"
	fi
fi
detail_lines=$(wc -l <"$detail_log" | tr -d ' ')

if [ -n "${GITHUB_STEP_SUMMARY:-}" ]; then
	{
		echo "### ${title} failed (exit ${rc})"
		echo ""

		has_details=0

		if [ "$target_count" -eq 1 ]; then
			echo "- **Failed target**: \`${targets}\`"
			has_details=1
		elif [ "$target_count" -gt 1 ]; then
			echo "- **Failed targets**:"
			while IFS= read -r t; do
				[ -z "$t" ] && continue
				echo "  - \`${t}\`"
			done <<<"$targets"
			has_details=1
		elif [ "$leaf_count" -eq 1 ]; then
			echo "- **Failed derivation**: \`${leaf_drvs}\`"
			has_details=1
		elif [ "$leaf_count" -gt 1 ]; then
			echo "- **Failed derivations**:"
			while IFS= read -r d; do
				[ -z "$d" ] && continue
				echo "  - \`${d}\`"
			done <<<"$leaf_drvs"
			has_details=1
		fi

		if [ "$hook_count" -eq 1 ]; then
			IFS=$'\t' read -r h detail <<<"$hooks"
			if [ -n "$detail" ]; then
				echo "- **Failed hook**: \`${h}\`: ${detail}"
			else
				echo "- **Failed hook**: \`${h}\`"
			fi
			has_details=1
		elif [ "$hook_count" -gt 1 ]; then
			echo "- **Failed hooks**:"
			while IFS=$'\t' read -r h detail; do
				[ -z "$h" ] && continue
				if [ -n "$detail" ]; then
					echo "  - \`${h}\`: ${detail}"
				else
					echo "  - \`${h}\`"
				fi
			done <<<"$hooks"
			has_details=1
		fi

		if [ "$error_count" -eq 1 ]; then
			echo "- **Error**: ${errors}"
			has_details=1
		elif [ "$error_count" -gt 1 ]; then
			echo "- **Errors**:"
			while IFS= read -r line; do
				[ -z "$line" ] && continue
				echo "  - ${line}"
			done <<<"$errors"
			has_details=1
		fi

		if [ -n "$dep_drvs" ]; then
			chain=$(
				{
					[ -n "$leaf_drvs" ] && printf '%s\n' "$leaf_drvs"
					printf '%s\n' "$dep_drvs"
				} | awk '
				!seen[$0]++ { items[++n] = $0 }
				END {
					if (n <= 6) {
						for (i = 1; i <= n; i++) printf "%s`%s`", (i > 1 ? " → " : ""), items[i]
					} else {
						printf "`%s` → `%s` → `%s` → … (+%d more) → `%s` → `%s`", items[1], items[2], items[3], n - 5, items[n - 1], items[n]
					}
				}
				'
			)
			echo "- **Failure chain**: ${chain}"
			has_details=1
		fi

		if [ "$has_details" -eq 0 ]; then
			echo "- **Summary**: ${build_reason:-Command exited with code ${rc}}"
		fi

		if [ "$detail_lines" -gt 0 ]; then
			echo ""
			echo "<details>"
			echo "<summary>Failure output (${detail_lines} lines)</summary>"
			echo ""
			echo '````text'
			cat "$detail_log"
			echo '````'
			echo ""
			echo "</details>"
		fi
	} >>"$GITHUB_STEP_SUMMARY"
fi

exit "$rc"
