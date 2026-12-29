# Structured GitHub Actions error annotations and job summaries for Nix & nix-fast-build.

def escape-gh-prop [s: string] {
    (
        $s
        | str replace --all "%" "%25"
        | str replace --all "\r" "%0D"
        | str replace --all "\n" "%0A"
        | str replace --all ":" "%3A"
        | str replace --all "," "%2C"
    )
}

def escape-gh-msg [s: string] {
    (
        $s
        | str replace --all "%" "%25"
        | str replace --all "\r" "%0D"
        | str replace --all "\n" "%0A"
    )
}

export def format-annotation [
    title: string
    msg: string
    --file: string = ""
    --line: int = 0
    --col: int = 0
] {
    mut props = []
    if ($file | is-not-empty) {
        $props = ($props | append $"file=(escape-gh-prop $file)")
        if $line > 0 {
            $props = ($props | append $"line=($line)")
        }
        if $col > 0 {
            $props = ($props | append $"col=($col)")
        }
    }
    $props = ($props | append $"title=(escape-gh-prop $title)")
    $"::error ($props | str join ',')::(escape-gh-msg $msg)"
}

# Normalize a Nix source path into a repo-relative path suitable for GitHub Actions `file=`.
# Returns "" for external paths (e.g. nixpkgs in /nix/store or «nix-internal»).
export def normalize-repo-path [raw: string, root: string = ""] {
    let stripped = (
        $raw
        | ansi strip
        | str trim
        | str replace --regex ':[0-9]+:[0-9]+:?$' ''
        | str trim --right --char ':'
    )
    if ($stripped | is-empty) or ($stripped | str starts-with "«") {
        return ""
    }
    let from_store = $stripped | parse --regex '^/nix/store/[^/]+-source/(?P<rel>.+)$'
    if ($from_store | is-not-empty) {
        return $from_store.0.rel
    }
    if ($root | is-not-empty) {
        let prefix = $"($root | str trim --right --char '/')/"
        if ($stripped | str starts-with $prefix) {
            return ($stripped | str substring ($prefix | str length)..)
        }
    }
    if not ($stripped | str starts-with "/") {
        return $stripped
    }
    ""
}

def short-drv-name [drv_path: string] {
    (
        $drv_path
        | str replace --regex '^/nix/store/[^-]+-' ''
        | str replace --regex '\.drv$' ''
    )
}

# Extract Nix `Last N log lines:` (`> ...`) lines from a failure message when present.
def extract-quoted-log-lines [text: string] {
    mut in_log = false
    mut out = []
    for line in ($text | lines) {
        let clean = $line | str trim --right --char "\r"
        if $clean =~ '^\s*Last [0-9]+ log lines:\s*$' {
            $in_log = true
            continue
        }
        if $in_log {
            if $clean =~ '^\s*>' {
                $out = ($out | append ($clean | str replace --regex '^\s*>\s?' ''))
            } else {
                $in_log = false
            }
        }
    }
    $out
}

# Extract generic pre-commit/prek hook failures, first diagnostic line, and Nix `Reason:`
# from an already-isolated derivation failure log.
export def extract-log-details [log_text: string] {
    let clean_text = $log_text | ansi strip
    let quoted = (extract-quoted-log-lines $clean_text)
    let log_lines = if ($quoted | is-not-empty) {
        $quoted
    } else {
        $clean_text | lines | each { str trim --right --char "\r" }
    }

    let reason_matches = (
        $clean_text
        | lines
        | each {|l| $l | parse --regex '^\s*Reason:\s+(?P<r>.+?)\.?\s*$' }
        | flatten
        | where {|row| not ($row.r =~ 'dependenc(y|ies) failed') }
    )
    let reason = if ($reason_matches | is-not-empty) { $reason_matches.0.r } else { "" }

    let diag_re = '(error:|ERROR:|Error:|error\[|FAIL:|FAILED|AssertionError|panic:|\[[EW][0-9]+|:[0-9]+(:[0-9]+)?:)'
    let wrapper_re = "(Cannot build '/nix/store/|builder for '/nix/store/.* failed|dependencies of derivation .* failed)"

    # Parse generic `- hook id: <name>` blocks when present.
    mut hooks = []
    mut cur_hook = ""
    mut h_diag = ""
    mut h_meta = ""
    mut h_first = ""

    for line in $log_lines {
        let hook_match = $line | parse --regex '^\s*-\s*hook id:\s*(?P<id>[A-Za-z0-9._-]+)'
        if ($hook_match | is-not-empty) {
            if ($cur_hook | is-not-empty) {
                let d = if ($h_diag | is-not-empty) { $h_diag } else if ($h_meta | is-not-empty) { $h_meta } else { $h_first }
                $hooks = ($hooks | append {id: $cur_hook, detail: $d})
            }
            $cur_hook = $hook_match.0.id
            $h_diag = ""
            $h_meta = ""
            $h_first = ""
            continue
        }
        if ($cur_hook | is-empty) {
            continue
        }
        if ($line =~ '^[A-Za-z0-9._-]+\.\.\.') or ($line =~ '^(Running phase:|For full logs, run:|warning:|error:)') {
            let d = if ($h_diag | is-not-empty) { $h_diag } else if ($h_meta | is-not-empty) { $h_meta } else { $h_first }
            $hooks = ($hooks | append {id: $cur_hook, detail: $d})
            $cur_hook = ""
            $h_diag = ""
            $h_meta = ""
            $h_first = ""
            continue
        }
        let t = $line | str trim
        if ($t | is-empty) or ($t =~ '^-\s*(exit code|duration):') or ($t =~ '^>>+\s') {
            continue
        }
        if $t =~ '^-\s*files were modified by this hook' {
            $h_meta = "files were modified by this hook"
            continue
        }
        if $t =~ '^>\s+[^>]' {
            let callout = $t | str replace --regex '^>\s+' ''
            if ($h_diag | is-empty) { $h_diag = $callout }
            if ($h_first | is-empty) { $h_first = $callout }
        } else {
            if ($h_diag | is-empty) and ($t =~ $diag_re) {
                $h_diag = $t
            }
            if ($h_first | is-empty) { $h_first = $t }
        }
    }
    if ($cur_hook | is-not-empty) {
        let d = if ($h_diag | is-not-empty) { $h_diag } else if ($h_meta | is-not-empty) { $h_meta } else { $h_first }
        $hooks = ($hooks | append {id: $cur_hook, detail: $d})
    }
    let uniq_hooks = $hooks | uniq-by id

    let diag = if ($uniq_hooks | is-not-empty) {
        ""
    } else {
        let found = (
            $log_lines
            | each { str trim }
            | where {|t|
                ($t | is-not-empty) and (not ($t =~ $wrapper_re)) and (
                    ($t =~ '^(error:|ERROR:|Error:|error\[|FAIL:|FAILED|AssertionError|panic:)')
                    or ($t =~ ':[0-9]+(:[0-9]+)?:(\s*(error|ERROR|Error)|.*\[[EW][0-9]+\])')
                    or ($t =~ '\[[EW][0-9]+\]')
                )
            }
        )
        if ($found | is-not-empty) { $found.0 } else { "" }
    }

    {
        hooks: $uniq_hooks
        diag: $diag
        reason: $reason
        log_lines: $log_lines
    }
}

def format-chain [leaves: list<string>, deps: list<string>] {
    let items = $leaves | append $deps | uniq
    let n = $items | length
    if $n <= 6 {
        $items | each {|x| $"`($x)`" } | str join " → "
    } else {
        let head = (
            $items
            | first 3
            | each {|x| $"`($x)`" }
            | str join " → "
        )
        let tail = (
            $items
            | last 2
            | each {|x| $"`($x)`" }
            | str join " → "
        )
        $"($head) → … \(+($n - 5) more\) → ($tail)"
    }
}

# Build annotations + compact Markdown summary from Nix `--log-format internal-json` events.
export def parse-nix-json-events [
    events: list<record>
    title: string
    --repo-root: string = ""
    --exit-code: int = 1
] {
    mut targets = []
    mut leaf_drvs = []
    mut dep_drvs = []
    mut eval_errors = []
    mut block_diags = []
    mut hooks = []
    mut detail_blocks = []
    mut fallback_reason = ""
    mut pending_target = ""

    for ev in $events {
        if ($ev.action? | default "") != "msg" or ($ev.level? | default 99) != 0 {
            continue
        }
        let msg_clean = (
            $ev.msg?
            | default ""
            | ansi strip
            | str trim
        )
        if ($msg_clean | is-empty) {
            continue
        }

        if $msg_clean =~ '^❌\s+' {
            let t = $msg_clean | str replace --regex '^❌\s+' '' | str trim
            if not ($t =~ '^/nix/store/.*\.drv(\^.*)?$') and ($t | is-not-empty) {
                $pending_target = $t
                if not ($t in $targets) {
                    $targets = ($targets | append $t)
                }
            }
            continue
        }

        let raw = (
            $ev.raw_msg?
            | default $msg_clean
            | ansi strip
            | str trim
        )
        let drv_match = $raw | parse --regex "Cannot build '(?P<drv>/nix/store/[^']+\\.drv)'"
        if ($drv_match | is-not-empty) {
            let drv = (short-drv-name $drv_match.0.drv)
            if $raw =~ 'dependenc(y|ies) failed' {
                if not ($drv in $dep_drvs) { $dep_drvs = ($dep_drvs | append $drv) }
            } else {
                if not ($drv in $leaf_drvs) { $leaf_drvs = ($leaf_drvs | append $drv) }
                let details = (extract-log-details $raw)
                if ($fallback_reason | is-empty) and ($details.reason | is-not-empty) {
                    $fallback_reason = $details.reason
                }
                if ($details.hooks | is-not-empty) {
                    $hooks = ($hooks | append $details.hooks | uniq-by id)
                } else if ($details.diag | is-not-empty) {
                    if not ($details.diag in ($block_diags | get msg)) {
                        $block_diags = ($block_diags | append {drv: $drv, msg: $details.diag})
                    }
                }
                if ($details.log_lines | is-not-empty) {
                    $detail_blocks = (
                        $detail_blocks
                        | append {name: $drv, lines: $details.log_lines}
                    )
                }
            }
            $pending_target = ""
            continue
        }

        # Nix evaluation / CLI error: `raw_msg` already isolates the root error, and
        # `file`/`line`/`column` come directly from Nix's JSON.
        let err_line = (
            $raw
            | lines
            | where { str trim | is-not-empty }
            | first
            | default ""
            | str trim
        )
        if ($err_line | is-not-empty) {
            let formatted_err = if $err_line =~ '^(error:|ERROR:)' {
                $err_line
            } else {
                $"error: ($err_line)"
            }
            let file = normalize-repo-path ($ev.file? | default "") $repo_root
            let line = if $ev.line? != null {
                $ev.line | into int
            } else {
                0
            }
            let col = if $ev.column? != null {
                $ev.column | into int
            } else {
                0
            }
            if not ($formatted_err in ($eval_errors | get msg)) {
                $eval_errors = ($eval_errors | append {
                    msg: $formatted_err
                    file: $file
                    line: $line
                    col: $col
                    trace: $msg_clean
                })
            }
        }
        $pending_target = ""
    }

    let target_count = $targets | length
    let leaf_count = $leaf_drvs | length
    let multi = ($target_count > 1) or (($detail_blocks | length) > 1)

    let ann_title = if $target_count == 1 {
        $"($title) — ($targets.0)"
    } else if $target_count == 0 and $leaf_count == 1 {
        $"($title) — ($leaf_drvs.0)"
    } else {
        $title
    }

    mut annotations = []
    let max_ann = 5

    if $target_count > 1 {
        $annotations = (
            $annotations
            | append (
                format-annotation $ann_title $"Failed targets: ($targets | str join ', ')"
            )
        )
    }
    for err in $eval_errors {
        if ($annotations | length) >= $max_ann { break }
        $annotations = (
            $annotations
            | append (
                format-annotation $ann_title $err.msg --file $err.file --line $err.line --col $err.col
            )
        )
    }
    for diag in $block_diags {
        if ($annotations | length) >= $max_ann { break }
        let m = if $multi and ($diag.drv | is-not-empty) { $"($diag.drv): ($diag.msg)" } else { $diag.msg }
        $annotations = ($annotations | append (format-annotation $ann_title $m))
    }
    for h in $hooks {
        if ($annotations | length) >= $max_ann { break }
        let m = if ($h.detail | is-not-empty) { $"($h.id): ($h.detail)" } else { $"Failed hook: ($h.id)" }
        $annotations = ($annotations | append (format-annotation $ann_title $m))
    }
    if ($annotations | is-empty) or ($target_count > 1 and ($annotations | length) == 1) {
        let fb = if ($fallback_reason | is-not-empty) {
            $fallback_reason
        } else if ($annotations | is-empty) {
            $"Command exited with code ($exit_code)"
        } else {
            ""
        }
        if ($fb | is-not-empty) {
            $annotations = ($annotations | append (format-annotation $ann_title $fb))
        }
    }

    # Build compact standard Markdown summary (collapsed `<details>` for log/trace lines).
    mut md = [$"### ($title) failed \(exit ($exit_code)\)" ""]
    mut has_bullets = false

    if $target_count == 1 {
        $md = ($md | append $"- **Failed target**: `($targets.0)`")
        $has_bullets = true
    } else if $target_count > 1 {
        $md = ($md | append "- **Failed targets**:")
        for t in $targets { $md = ($md | append $"  - `($t)`") }
        $has_bullets = true
    } else if $leaf_count == 1 {
        $md = ($md | append $"- **Failed derivation**: `($leaf_drvs.0)`")
        $has_bullets = true
    } else if $leaf_count > 1 {
        $md = ($md | append "- **Failed derivations**:")
        for d in $leaf_drvs { $md = ($md | append $"  - `($d)`") }
        $has_bullets = true
    }

    if ($hooks | length) == 1 {
        let h = $hooks.0
        let suffix = if ($h.detail | is-not-empty) { $": ($h.detail)" } else { "" }
        $md = ($md | append $"- **Failed hook**: `($h.id)`($suffix)")
        $has_bullets = true
    } else if ($hooks | length) > 1 {
        $md = ($md | append "- **Failed hooks**:")
        for h in $hooks {
            let suffix = if ($h.detail | is-not-empty) { $": ($h.detail)" } else { "" }
            $md = ($md | append $"  - `($h.id)`($suffix)")
        }
        $has_bullets = true
    }

    let all_errs = (
        ($eval_errors | get msg)
        | append ($block_diags | each {|d| if $multi { $"`($d.drv)`: ($d.msg)" } else { $d.msg } })
    )
    if ($all_errs | length) == 1 {
        $md = ($md | append $"- **Error**: ($all_errs.0)")
        $has_bullets = true
    } else if ($all_errs | length) > 1 {
        $md = ($md | append "- **Errors**:")
        for e in $all_errs { $md = ($md | append $"  - ($e)") }
        $has_bullets = true
    }

    if ($dep_drvs | is-not-empty) {
        $md = ($md | append $"- **Failure chain**: (format-chain $leaf_drvs $dep_drvs)")
        $has_bullets = true
    }

    if not $has_bullets {
        let fb = if ($fallback_reason | is-not-empty) { $fallback_reason } else { $"Command exited with code ($exit_code)" }
        $md = ($md | append $"- **Summary**: ($fb)")
    }

    let detail_lines = if ($detail_blocks | is-not-empty) {
        if ($detail_blocks | length) == 1 {
            $detail_blocks.0.lines | last 100
        } else {
            (
                $detail_blocks
                | each {|b| [$"=== ($b.name) ===" ...$b.lines ""] }
                | flatten
                | last 100
            )
        }
    } else if ($eval_errors | is-not-empty) {
        $eval_errors | each { get trace } | str join "\n\n" | lines | last 60
    } else {
        []
    }

    if ($detail_lines | is-not-empty) {
        $md = (
            $md
            | append ""
            | append "<details>"
            | append $"<summary>Failure output \(($detail_lines | length) lines\)</summary>"
            | append ""
            | append "````text"
            | append $detail_lines
            | append "````"
            | append ""
            | append "</details>"
        )
    }

    {
        annotations: $annotations
        summary: ($md | str join "\n")
    }
}

# Extract root `error:` line and repo-relative file/line/col from a nix-eval-jobs trace string.
def parse-eval-trace [body: string, repo_root: string] {
    let ls = $body | ansi strip | lines
    let err_lines = (
        $ls
        | each { str trim }
        | where {|l| $l =~ '^(error:|ERROR:)\s*\S' }
    )
    let msg = if ($err_lines | is-not-empty) {
        $err_lines | last
    } else {
        $ls | each { str trim } | where { is-not-empty } | first | default "Evaluation failed"
    }

    let loc_matches = (
        $ls
        | each {|l| $l | parse --regex '^\s*at\s+(?P<path>[^:]+):(?P<line>[0-9]+):(?P<col>[0-9]+):' }
        | flatten
        | where {|loc| (normalize-repo-path $loc.path $repo_root | is-not-empty) }
    )
    if ($loc_matches | is-not-empty) {
        let last_loc = $loc_matches | last
        {
            msg: $msg
            file: (normalize-repo-path $last_loc.path $repo_root)
            line: ($last_loc.line | into int)
            col: ($last_loc.col | into int)
        }
    } else {
        {
            msg: $msg
            file: ""
            line: 0
            col: 0
        }
    }
}

# Build GitHub Actions annotations from nix-fast-build's structured JUnit XML report.
# (nix-fast-build already writes `# nix-fast-build Results` to `$GITHUB_STEP_SUMMARY`.)
export def parse-junit-report [
    xml_text: string
    title: string
    --repo-root: string = ""
    --exit-code: int = 1
] {
    let doc = $xml_text | from xml
    let suites = $doc.content? | default [] | where {|n| $n.tag? == "testsuite" }
    let testcases = (
        $suites
        | each {|s| $s.content? | default [] | where {|n| $n.tag? == "testcase" } }
        | flatten
    )

    mut attrs = []
    mut eval_errors = []
    mut build_diags = []
    mut hooks = []
    mut fallback_reason = ""

    for tc in $testcases {
        let failures = $tc.content? | default [] | where {|n| $n.tag? == "failure" }
        if ($failures | is-empty) {
            continue
        }
        let f = $failures.0
        let attr = $tc.attributes.name? | default "" | str trim --char '"'
        let kind = $tc.attributes.classname? | default "Build"
        let fail_msg = (
            $f.attributes.message?
            | default ""
            | ansi strip
            | str trim
        )
        let body = (
            $f.content?
            | default []
            | each {|c| $c.content? | default "" }
            | str join ""
            | ansi strip
        )

        if ($attr | is-not-empty) and not ($attr in $attrs) {
            $attrs = ($attrs | append $attr)
        }

        if $kind == "Eval" {
            let parsed = (
                parse-eval-trace (if ($body | is-not-empty) { $body } else { $fail_msg }) $repo_root
            )
            if not ($parsed.msg in ($eval_errors | get msg)) {
                $eval_errors = ($eval_errors | append $parsed)
            }
        } else {
            # Find the leaf failing derivation in this build failure body when present.
            let leaf_match = (
                $body
                | parse --regex "Cannot build '(?P<drv>/nix/store/[^']+\\.drv)'\\.\\s*\\n\\s*Reason:\\s+(?P<reason>[^\\n]+)"
                | where {|m| not ($m.reason =~ 'dependenc(y|ies) failed') }
            )
            let drv = if ($leaf_match | is-not-empty) {
                short-drv-name $leaf_match.0.drv
            } else {
                $attr
            }
            let details = (extract-log-details $body)
            if ($fallback_reason | is-empty) {
                $fallback_reason = if ($details.reason | is-not-empty) { $details.reason } else { $fail_msg }
            }
            if ($details.hooks | is-not-empty) {
                $hooks = ($hooks | append $details.hooks | uniq-by id)
            } else if ($details.diag | is-not-empty) {
                if not ($details.diag in ($build_diags | get msg)) {
                    $build_diags = ($build_diags | append {drv: $drv, msg: $details.diag})
                }
            }
        }
    }

    let attr_count = $attrs | length
    let ann_title = if $attr_count == 1 {
        $"($title) — ($attrs.0)"
    } else {
        $title
    }

    mut annotations = []
    let max_ann = 5

    if $attr_count > 1 {
        $annotations = (
            $annotations
            | append (
                format-annotation $ann_title $"Failed targets: ($attrs | str join ', ')"
            )
        )
    }
    for err in $eval_errors {
        if ($annotations | length) >= $max_ann { break }
        $annotations = (
            $annotations
            | append (
                format-annotation $ann_title $err.msg --file $err.file --line $err.line --col $err.col
            )
        )
    }
    for d in $build_diags {
        if ($annotations | length) >= $max_ann { break }
        let m = if $attr_count > 1 and ($d.drv | is-not-empty) { $"($d.drv): ($d.msg)" } else { $d.msg }
        $annotations = ($annotations | append (format-annotation $ann_title $m))
    }
    for h in $hooks {
        if ($annotations | length) >= $max_ann { break }
        let m = if ($h.detail | is-not-empty) { $"($h.id): ($h.detail)" } else { $"Failed hook: ($h.id)" }
        $annotations = ($annotations | append (format-annotation $ann_title $m))
    }
    if ($annotations | is-empty) or ($attr_count > 1 and ($annotations | length) == 1) {
        let fb = if ($fallback_reason | is-not-empty) {
            $fallback_reason
        } else if ($annotations | is-empty) {
            $"Command exited with code ($exit_code)"
        } else {
            ""
        }
        if ($fb | is-not-empty) {
            $annotations = ($annotations | append (format-annotation $ann_title $fb))
        }
    }

    {
        annotations: $annotations
        has_failures: ($attr_count > 0)
    }
}
