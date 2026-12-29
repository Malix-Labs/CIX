#!/usr/bin/env bash
set -euo pipefail

title="${1:?usage: run-with-summary.sh <title> <cmd> [args...]}"
shift

tmpdir=$(mktemp -d)
trap 'rm -rf "$tmpdir"' EXIT

log="${tmpdir}/raw.log"
clean="${tmpdir}/clean.log"
norm="${tmpdir}/norm.log"
drv_blocks="${tmpdir}/drv_blocks.log"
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

# Also produce a view with nix-fast-build's `"<attr>"> ` log prefix stripped so Nix log
# blocks (`Last N log lines:` / `> ...` / `Cannot build` / `Reason:`) parse uniformly.
awk '{ sub(/^"[^"]+">[[:space:]]?/, ""); print }' "$clean" >"$norm"

# Extract Nix `Last N log lines:` (`> ...`) blocks with explicit `=== <drv> ===` block markers.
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
		print "=== " block_drv[i] " ==="
		print block_lines[i]
	}
}
' "$norm" >"$drv_blocks"

block_count=$(awk '/^=== .* ===$/ { n++ } END { print n + 0 }' "$drv_blocks")

# Extract failing targets: nix flake check (`❌ <attr>`) and nix-fast-build (`Failed attributes: ...`).
# Strips flake path prefixes + quotes from nix-fast-build refs (`/abs/path#."attr"` -> `attr`),
# and ignores raw store `.drv` paths printed by `nix run`/`nix build` (`❌ /nix/store/...drv^out`).
targets=$(awk '
function trim(s) { gsub(/^[[:space:]]+|[[:space:]]+$/, "", s); return s }
function clean_attr(s) {
	s = trim(s)
	if (s ~ /#/) sub(/^[^#]*#/, "", s)
	sub(/^\./, "", s)
	gsub(/^"|"$/, "", s)
	return trim(s)
}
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
		n = split(rest, parts, /[[:space:],]+/)
		for (i = 1; i <= n; i++) {
			t = clean_attr(parts[i])
			if (t != "" && !seen[t]++) print t
		}
	}
}
' "$norm")

# Extract failing derivations, separating leaf build failures from cascading dependents.
# Handles both classic Nix (`dependencies of derivation ... failed`) and Determinate Nix
# two-line blocks (`Cannot build '...drv'.` followed by `Reason: N dependency/dependencies failed.`).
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
		if (!seen_dep[pending_path]++) dep_order[++dep_n] = short_name(pending_path)
	} else {
		if (!seen_leaf[pending_path]++) leaf_order[++leaf_n] = short_name(pending_path)
	}
	pending_path = ""
	pending_is_dep = 0
}
{
	if (pending_path != "" && $0 ~ /^[[:space:]]*Reason:[[:space:]]+/) {
		if ($0 ~ /dependenc(y|ies) failed/) pending_is_dep = 1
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
' "$norm")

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
' "$norm")

# Parse each derivation log block independently:
# - Blocks with `- hook id:` yield failed pre-commit/prek hooks (`HOOK\t<id>\t<detail>`).
# - Blocks without hooks yield their first generic diagnostic line (`DIAG\t<drv>\t<msg>`).
# Also fall back to scanning `$clean` for hooks if there were no `Last N log lines:` blocks.
block_src="$drv_blocks"
if [ ! -s "$drv_blocks" ]; then
	block_src="$clean"
fi

block_findings=$(awk -v has_blocks="$([ -s "$drv_blocks" ] && echo 1 || echo 0)" '
function trim(s) { gsub(/^[[:space:]]+|[[:space:]]+$/, "", s); return s }
function flush_hook(    d) {
	if (cur_hook == "") return
	d = (h_diag != "" ? h_diag : (h_meta != "" ? h_meta : h_first))
	if (!(cur_hook in hook_seen)) {
		hook_order[++hook_n] = cur_hook
		hook_seen[cur_hook] = d
	} else if (hook_seen[cur_hook] == "" && d != "") {
		hook_seen[cur_hook] = d
	}
	cur_hook = ""; h_diag = ""; h_meta = ""; h_first = ""
}
function flush_block() {
	flush_hook()
	if (has_blocks && !blk_has_hooks && blk_diag != "" && !diag_seen[blk_diag]++) {
		diag_drv[++diag_n] = blk_drv
		diag_msg[diag_n] = blk_diag
	}
	blk_has_hooks = 0
	blk_diag = ""
}
{
	if (has_blocks && $0 ~ /^=== .* ===$/) {
		flush_block()
		blk_drv = $0
		sub(/^=== /, "", blk_drv)
		sub(/ ===$/, "", blk_drv)
		next
	}

	if ($0 ~ /^[[:space:]]*-[[:space:]]*hook id:[[:space:]]*[A-Za-z0-9._-]+/) {
		flush_hook()
		blk_has_hooks = 1
		h = $0
		sub(/^[[:space:]]*-[[:space:]]*hook id:[[:space:]]*/, "", h)
		sub(/[[:space:]].*$/, "", h)
		cur_hook = h
		next
	}

	if (cur_hook != "") {
		if ($0 ~ /^[A-Za-z0-9._-]+\.\.\./ || $0 ~ /^(Running phase:|For full logs, run:|warning:|error:)/) {
			flush_hook()
		} else {
			t = trim($0)
			if (t == "" || t ~ /^-[[:space:]]*(exit code|duration):/) next
			if (t ~ /^-[[:space:]]*files were modified by this hook/) {
				h_meta = "files were modified by this hook"
				next
			}
			if (t ~ /^>>+[[:space:]]/) next
			if (t ~ /^>[[:space:]]+[^>]/) {
				sub(/^>[[:space:]]+/, "", t)
				if (h_diag == "") h_diag = t
			} else if (h_diag == "" && (t ~ /(error:|ERROR:|Error:|error\[|FAIL|AssertionError|panic:|\[[EW][0-9]+|:[0-9]+(:[0-9]+)?:)/)) {
				h_diag = t
			}
			if (h_first == "") h_first = t
			next
		}
	}

	if (has_blocks && !blk_has_hooks && blk_diag == "") {
		t = trim($0)
		if (t != "" && (t ~ /^(error:|ERROR:|Error:|error\[|FAIL:|FAILED|AssertionError|panic:)/ || t ~ /:[0-9]+(:[0-9]+)?:[[:space:]]*(error|ERROR|Error)/ || t ~ /\[[EW][0-9]+\]/)) {
			blk_diag = t
		}
	}
}
END {
	flush_block()
	for (i = 1; i <= hook_n; i++) {
		h = hook_order[i]
		print "HOOK\t" h "\t" hook_seen[h]
	}
	for (i = 1; i <= diag_n; i++) {
		print "DIAG\t" diag_drv[i] "\t" diag_msg[i]
	}
}
' "$block_src")

hooks=$(printf '%s\n' "$block_findings" | awk -F '\t' '$1 == "HOOK" { print $2 "\t" $3 }')
block_diags=$(printf '%s\n' "$block_findings" | awk -F '\t' '$1 == "DIAG" { print $2 "\t" $3 }')

# Extract Nix eval/CLI root-cause errors from `$clean` (outside `> ` blocks and `"<attr>"> `
# live-streamed build logs). Skips bare `error:` headers, build wrappers, and nix-fast-build logs.
nix_errors=$(awk '
function trim(s) { gsub(/^[[:space:]]+|[[:space:]]+$/, "", s); return s }
{
	if ($0 ~ /^"[^"]+">/) next
	if ($0 ~ /^[[:space:]]*Last [0-9]+ log lines:[[:space:]]*$/) { in_log = 1; next }
	if (in_log) {
		if ($0 ~ /^[[:space:]]*>/) next
		in_log = 0
	}
	if ($0 ~ /^[[:space:]]*(error:|ERROR:)[[:space:]]*[^[:space:]]/) {
		if ($0 ~ /Cannot build '\''\/nix\/store\// || $0 ~ /builder for '\''\/nix\/store\/.* failed/ || $0 ~ /dependencies of derivation .* failed/) next
		if ($0 ~ /^ERROR:nix_fast_build:/) next
		e = trim($0)
		if (e != "" && !seen[e]++) print e
	}
}
' "$clean")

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
diag_count=$(line_count "$block_diags")
nix_err_count=$(line_count "$nix_errors")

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

# Emit up to 5 combined annotations (staying well under GitHub's 10/step limit).
emitted=0
max_annotations=5
multi_context=$((target_count > 1 || block_count > 1))

if [ "$target_count" -gt 1 ]; then
	joined_targets=$(printf '%s\n' "$targets" | paste -sd, - | sed 's/,/, /g')
	emit_error "$ann_title" "Failed targets: ${joined_targets}"
	emitted=$((emitted + 1))
fi

if [ -n "$block_diags" ]; then
	while IFS=$'\t' read -r drv msg; do
		[ -z "$msg" ] && continue
		[ "$emitted" -ge "$max_annotations" ] && break
		if [ "$multi_context" -eq 1 ] && [ -n "$drv" ]; then
			emit_error "$ann_title" "${drv}: ${msg}"
		else
			emit_error "$ann_title" "$msg"
		fi
		emitted=$((emitted + 1))
	done <<<"$block_diags"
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

if [ -n "$nix_errors" ]; then
	while IFS= read -r line; do
		[ -z "$line" ] && continue
		[ "$emitted" -ge "$max_annotations" ] && break
		emit_error "$ann_title" "$line"
		emitted=$((emitted + 1))
	done <<<"$nix_errors"
fi

if [ "$emitted" -eq 0 ] || { [ "$target_count" -gt 1 ] && [ "$emitted" -eq 1 ]; }; then
	if [ -n "$build_reason" ]; then
		emit_error "$ann_title" "$build_reason"
	elif [ "$emitted" -eq 0 ]; then
		if [ "$leaf_count" -gt 1 ]; then
			joined_leaves=$(printf '%s\n' "$leaf_drvs" | paste -sd, - | sed 's/,/, /g')
			emit_error "$ann_title" "Failed derivations: ${joined_leaves}"
		else
			emit_error "$ann_title" "Command exited with code ${rc}"
		fi
	fi
fi

# Skip appending a duplicate step summary when nix-fast-build already wrote a populated one.
nfb_wrote_summary=0
if grep -q 'INFO:nix_fast_build\.report:CI summary written to ' "$clean" &&
	grep -qE 'ERROR:nix_fast_build:(BUILD|EVAL): [0-9]+ successes, [1-9][0-9]* failures' "$clean"; then
	nfb_wrote_summary=1
fi

if [ -n "${GITHUB_STEP_SUMMARY:-}" ] && [ "$nfb_wrote_summary" -eq 0 ]; then
	# Build clean collapsible detail log (prefer Nix `> ` failure logs over noisy full stdout).
	if [ -s "$drv_blocks" ]; then
		if [ "$block_count" -le 1 ]; then
			awk '!/^=== .* ===$/' "$drv_blocks" | tail -n 100 >"$detail_log"
		else
			tail -n 100 "$drv_blocks" >"$detail_log"
		fi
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

	# Combine nix_errors + block_diags for summary display.
	summary_errors=""
	if [ -n "$block_diags" ]; then
		while IFS=$'\t' read -r drv msg; do
			[ -z "$msg" ] && continue
			if [ "$multi_context" -eq 1 ] && [ -n "$drv" ]; then
				entry="\`${drv}\`: ${msg}"
			else
				entry="$msg"
			fi
			summary_errors="${summary_errors:+${summary_errors}$'\n'}${entry}"
		done <<<"$block_diags"
	fi
	if [ -n "$nix_errors" ]; then
		summary_errors="${summary_errors:+${summary_errors}$'\n'}${nix_errors}"
	fi
	summary_err_count=$(line_count "$summary_errors")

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

		if [ "$summary_err_count" -eq 1 ]; then
			echo "- **Error**: ${summary_errors}"
			has_details=1
		elif [ "$summary_err_count" -gt 1 ]; then
			echo "- **Errors**:"
			while IFS= read -r line; do
				[ -z "$line" ] && continue
				echo "  - ${line}"
			done <<<"$summary_errors"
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
