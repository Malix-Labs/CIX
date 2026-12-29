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
        if $line > 0 { $props = ($props | append $"line=($line)") }
        if $col > 0 { $props = ($props | append $"col=($col)") }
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
    $drv_path | str replace --regex '^/nix/store/[^-]+-' '' | str replace --regex '\.drv$' ''
}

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

def pick-hook-detail [diag: string, meta: string, first: string] {
    if ($diag | is-not-empty) {
        $diag
    } else if ($meta | is-not-empty) {
        $meta
    } else {
        $first
    }
}

# Extract failed pre-commit/prek hooks, first diagnostic line, and Nix `Reason:` from a build log.
export def extract-log-details [log_text: string] {
    let clean_text = $log_text | ansi strip
    let quoted = extract-quoted-log-lines $clean_text
    let log_lines = if ($quoted | is-not-empty) {
        $quoted
    } else {
        $clean_text | lines | each { str trim --right --char "\r" }
    }

    let all_reasons = (
        $clean_text
        | lines
        | each {|l| $l | parse --regex '^\s*Reason:\s+(?P<r>.+?)\.?\s*$' }
        | flatten
        | get r
    )
    let reason = (
        $all_reasons
        | where {|r| not ($r =~ 'dependenc(y|ies) failed') }
        | get -o 0
        | default ($all_reasons | get -o 0 | default "")
    )

    let diag_re = '(error:|ERROR:|Error:|error\[|FAIL:|FAILED|AssertionError|panic:|\[[EW][0-9]+|:[0-9]+(:[0-9]+)?:)'
    let wrapper_re = "(Cannot build '/nix/store/|builder for '/nix/store/.* failed|dependencies of derivation .* failed)"

    mut hooks = []
    mut cur_hook = ""
    mut h_diag = ""
    mut h_meta = ""
    mut h_first = ""

    for line in $log_lines {
        let hook_match = $line | parse --regex '^\s*-\s*hook id:\s*(?P<id>[A-Za-z0-9._-]+)'
        if ($hook_match | is-not-empty) {
            if ($cur_hook | is-not-empty) {
                $hooks = (
                    $hooks
                    | append {id: $cur_hook, detail: (pick-hook-detail $h_diag $h_meta $h_first)}
                )
            }
            $cur_hook = $hook_match.0.id
            $h_diag = ""
            $h_meta = ""
            $h_first = ""
            continue
        }
        if ($cur_hook | is-empty) { continue }
        if ($line =~ '^[A-Za-z0-9._-]+\.\.\.') or ($line =~ '^(Running phase:|For full logs, run:|warning:|error:)') {
            $hooks = (
                $hooks
                | append {id: $cur_hook, detail: (pick-hook-detail $h_diag $h_meta $h_first)}
            )
            $cur_hook = ""
            $h_diag = ""
            $h_meta = ""
            $h_first = ""
            continue
        }
        let t = $line | str trim
        if ($t | is-empty) or ($t =~ '^-\s*(exit code|duration):') or ($t =~ '^>>+\s') { continue }
        if $t =~ '^-\s*files were modified by this hook' {
            $h_meta = "files were modified by this hook"
            continue
        }
        if $t =~ '^>\s+[^>]' {
            let callout = $t | str replace --regex '^>\s+' ''
            if ($h_diag | is-empty) { $h_diag = $callout }
            if ($h_first | is-empty) { $h_first = $callout }
        } else {
            if ($h_diag | is-empty) and ($t =~ $diag_re) { $h_diag = $t }
            if ($h_first | is-empty) { $h_first = $t }
        }
    }
    if ($cur_hook | is-not-empty) {
        $hooks = (
            $hooks
            | append {id: $cur_hook, detail: (pick-hook-detail $h_diag $h_meta $h_first)}
        )
    }
    let uniq_hooks = $hooks | uniq-by id

    let diag = if ($uniq_hooks | is-not-empty) {
        ""
    } else {
        (
            $log_lines
            | each { str trim }
            | where {|t|
                ($t | is-not-empty) and (not ($t =~ $wrapper_re)) and (
                    ($t =~ '^(error:|ERROR:|Error:|error\[|FAIL:|FAILED|AssertionError|panic:)')
                    or ($t =~ ':[0-9]+(:[0-9]+)?:(\s*(error|ERROR|Error)|.*\[[EW][0-9]+\])')
                    or ($t =~ '\[[EW][0-9]+\]')
                )
            }
            | get -o 0
            | default ""
        )
    }

    {
        hooks: $uniq_hooks
        diag: $diag
        reason: $reason
        log_lines: $log_lines
    }
}

def build-annotations [
    title: string
    targets: list<string>
    leaf_drvs: list<string>
    eval_errors: list<record>
    block_diags: list<record>
    hooks: list<record>
    fallback_reason: string
    exit_code: int
    multi: bool
] {
    let target_count = $targets | length
    let ann_title = if $target_count == 1 {
        $"($title) — ($targets.0)"
    } else if $target_count == 0 and ($leaf_drvs | length) == 1 {
        $"($title) — ($leaf_drvs.0)"
    } else {
        $title
    }

    mut out = []
    let max_ann = 5

    if $target_count > 1 {
        $out = (
            $out
            | append (
                format-annotation $ann_title $"Failed targets: ($targets | str join ', ')"
            )
        )
    }
    for err in $eval_errors {
        if ($out | length) >= $max_ann { break }
        $out = (
            $out
            | append (
                format-annotation $ann_title $err.msg --file $err.file --line $err.line --col $err.col
            )
        )
    }
    for d in $block_diags {
        if ($out | length) >= $max_ann { break }
        let m = if $multi and ($d.drv | is-not-empty) { $"($d.drv): ($d.msg)" } else { $d.msg }
        $out = ($out | append (format-annotation $ann_title $m))
    }
    for h in $hooks {
        if ($out | length) >= $max_ann { break }
        let m = if ($h.detail | is-not-empty) { $"($h.id): ($h.detail)" } else { $"Failed hook: ($h.id)" }
        $out = ($out | append (format-annotation $ann_title $m))
    }
    if ($out | is-empty) or ($target_count > 1 and ($out | length) == 1) {
        let fb = if ($fallback_reason | is-not-empty) {
            $fallback_reason
        } else if ($out | is-empty) {
            $"Command exited with code ($exit_code)"
        } else {
            ""
        }
        if ($fb | is-not-empty) {
            $out = ($out | append (format-annotation $ann_title $fb))
        }
    }
    $out
}

def format-bullet-section [singular: string, plural: string, items: list<string>] {
    if ($items | is-empty) {
        []
    } else if ($items | length) == 1 {
        [$"- **($singular)**: ($items.0)"]
    } else {
        [
            $"- **($plural)**:"
            ...($items | each {|x| $"  - ($x)" })
        ]
    }
}

def format-chain [leaves: list<string>, deps: list<string>] {
    let items = $leaves | append $deps | uniq
    let n = $items | length
    if $n <= 6 {
        $items | each {|x| $"`($x)`" } | str join " → "
    } else {
        let head = $items | first 3 | each {|x| $"`($x)`" } | str join " → "
        let tail = $items | last 2 | each {|x| $"`($x)`" } | str join " → "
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

    for ev in $events {
        if ($ev.action? | default "") != "msg" or ($ev.level? | default 99) != 0 { continue }
        let msg_clean = $ev.msg? | default "" | ansi strip | str trim
        if ($msg_clean | is-empty) { continue }

        if $msg_clean =~ '^❌\s+' {
            let t = $msg_clean | str replace --regex '^❌\s+' '' | str trim
            if not ($t =~ '^/nix/store/.*\.drv(\^.*)?$') and ($t | is-not-empty) and not ($t in $targets) {
                $targets = ($targets | append $t)
            }
            continue
        }

        let raw = $ev.raw_msg? | default $msg_clean | ansi strip | str trim
        let drv_match = $raw | parse --regex "Cannot build '(?P<drv>/nix/store/[^']+\\.drv)'"
        if ($drv_match | is-not-empty) {
            let drv = short-drv-name $drv_match.0.drv
            if $raw =~ 'dependenc(y|ies) failed' {
                if not ($drv in $dep_drvs) { $dep_drvs = ($dep_drvs | append $drv) }
            } else {
                if not ($drv in $leaf_drvs) { $leaf_drvs = ($leaf_drvs | append $drv) }
                let details = extract-log-details $raw
                if ($fallback_reason | is-empty) and ($details.reason | is-not-empty) {
                    $fallback_reason = $details.reason
                }
                if ($details.hooks | is-not-empty) {
                    $hooks = ($hooks | append $details.hooks | uniq-by id)
                } else if ($details.diag | is-not-empty) and not ($details.diag in ($block_diags | get msg)) {
                    $block_diags = ($block_diags | append {drv: $drv, msg: $details.diag})
                }
                if ($details.log_lines | is-not-empty) {
                    $detail_blocks = (
                        $detail_blocks
                        | append {name: $drv, lines: $details.log_lines}
                    )
                }
            }
            continue
        }

        let err_line = $raw | lines | where { str trim | is-not-empty } | get -o 0 | default "" | str trim
        if ($err_line | is-not-empty) {
            let formatted_err = if $err_line =~ '^(error:|ERROR:)' { $err_line } else { $"error: ($err_line)" }
            if not ($formatted_err in ($eval_errors | get msg)) {
                $eval_errors = ($eval_errors | append {
                    msg: $formatted_err
                    file: (normalize-repo-path ($ev.file? | default "") $repo_root)
                    line: (if $ev.line? != null { $ev.line | into int } else { 0 })
                    col: (if $ev.column? != null { $ev.column | into int } else { 0 })
                    trace: $msg_clean
                })
            }
        }
    }

    let multi = (($targets | length) > 1) or (($detail_blocks | length) > 1)
    let annotations = (build-annotations
        $title
        $targets
        $leaf_drvs
        $eval_errors
        $block_diags
        $hooks
        $fallback_reason
        $exit_code
        $multi
    )

    let target_bullets = if ($targets | is-not-empty) {
        (format-bullet-section
            "Failed target"
            "Failed targets"
            ($targets | each {|t| $"`($t)`" })
        )
    } else {
        (format-bullet-section
            "Failed derivation"
            "Failed derivations"
            ($leaf_drvs | each {|d| $"`($d)`" })
        )
    }
    let hook_bullets = format-bullet-section "Failed hook" "Failed hooks" (
        $hooks | each {|h| if ($h.detail | is-not-empty) { $"`($h.id)`: ($h.detail)" } else { $"`($h.id)`" } }
    )
    let err_bullets = format-bullet-section "Error" "Errors" (
        ($eval_errors | get msg)
        | append ($block_diags | each {|d| if $multi { $"`($d.drv)`: ($d.msg)" } else { $d.msg } })
    )
    let chain_bullets = if ($dep_drvs | is-not-empty) {
        [$"- **Failure chain**: (format-chain $leaf_drvs $dep_drvs)"]
    } else {
        []
    }

    let bullets = $target_bullets | append $hook_bullets | append $err_bullets | append $chain_bullets
    mut md = [
        $"### ($title) failed \(exit ($exit_code)\)"
        ""
        ...(if ($bullets | is-not-empty) {
            $bullets
        } else {
            let fb = if ($fallback_reason | is-not-empty) { $fallback_reason } else { $"Command exited with code ($exit_code)" }
            [$"- **Summary**: ($fb)"]
        })
    ]

    let detail_lines = if ($detail_blocks | is-not-empty) {
        if ($detail_blocks | length) == 1 {
            $detail_blocks.0.lines | last 100
        } else {
            $detail_blocks | each {|b| [$"=== ($b.name) ===" ...$b.lines ""] } | flatten | last 100
        }
    } else if ($eval_errors | is-not-empty) {
        $eval_errors | each { get trace } | str join "\n\n" | lines | last 60
    } else {
        []
    }

    if ($detail_lines | is-not-empty) {
        $md = ($md | append [
            ""
            "<details>"
            $"<summary>Failure output \(($detail_lines | length) lines\)</summary>"
            ""
            "````text"
            ...$detail_lines
            "````"
            ""
            "</details>"
        ])
    }

    {
        annotations: $annotations
        summary: ($md | str join "\n")
    }
}

def parse-eval-trace [body: string, repo_root: string] {
    let ls = $body | ansi strip | lines
    let err_lines = $ls | each { str trim } | where {|l| $l =~ '^(error:|ERROR:)\s*\S' }
    let msg = if ($err_lines | is-not-empty) {
        $err_lines | last
    } else {
        $ls | each { str trim } | where { is-not-empty } | get -o 0 | default "Evaluation failed"
    }

    let loc = (
        $ls
        | each {|l| $l | parse --regex '^\s*at\s+(?P<path>[^:]+):(?P<line>[0-9]+):(?P<col>[0-9]+):' }
        | flatten
        | where {|m| normalize-repo-path $m.path $repo_root | is-not-empty }
        | last
    )
    if $loc != null {
        {
            msg: $msg
            file: (normalize-repo-path $loc.path $repo_root)
            line: ($loc.line | into int)
            col: ($loc.col | into int)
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
    let testcases = (
        $doc.content?
        | default []
        | where {|n| $n.tag? == "testsuite" }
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
        if ($failures | is-empty) { continue }
        let f = $failures.0
        let attr = $tc.attributes.name? | default "" | str trim --char '"'
        let kind = $tc.attributes.classname? | default "Build"
        let fail_msg = $f.attributes.message? | default "" | ansi strip | str trim
        let body = $f.content? | default [] | each {|c| $c.content? | default "" } | str join "" | ansi strip

        if ($attr | is-not-empty) and not ($attr in $attrs) {
            $attrs = ($attrs | append $attr)
        }

        if $kind == "Eval" {
            let parsed = parse-eval-trace (if ($body | is-not-empty) { $body } else { $fail_msg }) $repo_root
            if not ($parsed.msg in ($eval_errors | get msg)) {
                $eval_errors = ($eval_errors | append $parsed)
            }
        } else {
            let leaf_match = (
                $body
                | parse --regex "Cannot build '(?P<drv>/nix/store/[^']+\\.drv)'\\.\\s*\\n\\s*Reason:\\s+(?P<reason>[^\\n]+)"
                | where {|m| not ($m.reason =~ 'dependenc(y|ies) failed') }
            )
            let drv = if ($leaf_match | is-not-empty) { short-drv-name $leaf_match.0.drv } else { $attr }
            let details = extract-log-details $body
            if ($fallback_reason | is-empty) {
                $fallback_reason = if ($details.reason | is-not-empty) { $details.reason } else { $fail_msg }
            }
            if ($details.hooks | is-not-empty) {
                $hooks = ($hooks | append $details.hooks | uniq-by id)
            } else if ($details.diag | is-not-empty) and not ($details.diag in ($build_diags | get msg)) {
                $build_diags = ($build_diags | append {drv: $drv, msg: $details.diag})
            }
        }
    }

    (build-annotations
        $title
        $attrs
        []
        $eval_errors
        $build_diags
        $hooks
        $fallback_reason
        $exit_code
        (($attrs | length) > 1)
    )
}
