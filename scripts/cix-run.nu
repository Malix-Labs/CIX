use ./ci-report.nu [format-annotation parse-junit-report parse-nix-json-events]

export def resolve-impure-env [impure_env: string] {
    (
        $impure_env
        | lines
        | each { split row -r '\s+' }
        | flatten
        | where { is-not-empty }
        | each {|entry|
            if ($entry | str contains "=") {
                let parts = $entry | split row -n 2 "="
                if ($parts.0 | is-empty) {
                    error make {msg: $"Invalid impure-env entry \(missing name\): ($entry)"}
                }
                if ($parts.1 | is-not-empty) { $"($parts.0)=($parts.1)" }
            } else {
                let parts = if ($entry | str contains ":") {
                    $entry | split row -n 2 ":"
                } else {
                    [$entry $entry]
                }
                if ($parts.0 | is-empty) or ($parts.1 | is-empty) {
                    error make {msg: $"Invalid impure-env entry: ($entry)"}
                }
                let val = $env | get -o $parts.1
                if ($val | is-not-empty) {
                    if ($val =~ '\s') {
                        error make {msg: $"Invalid impure-env value for ($parts.0): values cannot contain whitespace or newlines"}
                    }
                    $"($parts.0)=($val)"
                }
            }
        }
        | compact
    )
}

export def resolve-target [target: string] {
    if ($target | path exists) and (($target | path type) == "dir") {
        $target | path expand
    } else {
        $target
    }
}

def render-nix-json-line [line: string] {
    if ($line | str starts-with "@nix ") {
        let ev = (
            try {
                $line | str substring 5.. | from json
            } catch {
                null
            }
        )
        if $ev == null {
            return
        }
        let action = $ev.action? | default ""
        if $action == "msg" {
            print --stderr ($ev.msg? | default "")
        } else if $action == "start" and ($ev.type? | default 0) == 105 {
            let text = $ev.text? | default ""
            if ($text | is-not-empty) {
                print --stderr $text
            }
        }
    } else if ($line | is-not-empty) {
        print --stderr $line
    }
}

def run-check-ci [flake_ref: string, rest: list<string>] {
    let tmp = (mktemp --suffix .jsonl)
    let rc = (
        try {
            (
                ^nix flake check
                --accept-flake-config
                --log-format internal-json
                $flake_ref
                ...$rest
                err+out>| tee { save --force $tmp }
                | lines
                | each {|line| render-nix-json-line $line }
                | ignore
            )
            0
        } catch {
            $env.LAST_EXIT_CODE
        }
    )

    if $rc != 0 {
        let events = (
            open --raw $tmp
            | lines
            | where {|l| $l | str starts-with "@nix " }
            | each {|l| try { $l | str substring 5.. | from json } catch { null } }
            | compact
        )
        rm --force $tmp
        let repo_root = $env.GITHUB_WORKSPACE? | default (pwd)
        let report = (
            parse-nix-json-events $events "CIX Check" --repo-root $repo_root --exit-code $rc
        )
        for ann in $report.annotations {
            print $ann
        }
        if ($env.GITHUB_STEP_SUMMARY? | is-not-empty) {
            $"($report.summary)\n" | save --append $env.GITHUB_STEP_SUMMARY
        }
        exit $rc
    }
    rm --force $tmp
}

def main [
    target: string = "."
    --system: string = ""
    --paths: string = ""
    --impure-env: string = "GITHUB_TOKEN"
    --dry-run
    --check
    ...rest: string
] {
    let flake_ref = (resolve-target $target)
    let impure_pairs = (resolve-impure-env $impure_env)
    let in_ci = ($env.GITHUB_ACTIONS? | default "") == "true"

    if ($impure_pairs | is-not-empty) {
        let line = $"extra-impure-env = ($impure_pairs | str join ' ')"
        $env.NIX_CONFIG = ([$env.NIX_CONFIG? $line] | where { is-not-empty } | str join "\n")
    }

    if $check {
        if $in_ci {
            run-check-ci $flake_ref $rest
        } else {
            ^nix flake check --accept-flake-config $flake_ref ...$rest
        }
        return
    }

    let sys = if ($system | is-empty) {
        (nix config show system | str trim)
    } else {
        $system
    }

    $env.CIX_SYSTEM = $sys
    $env.CIX_PATHS_JSON = $paths

    let select_expr = $"flake: \(($env.CIX_RUN_NIX | open --raw)\) flake"
    let extra = if $dry_run { [--dry-run] } else { [] }

    let has_result_file = (
        $rest
        | any {|a| $a == "--result-file" or ($a | str starts-with "--result-file=") }
    )
    let result_xml = if $in_ci and not $has_result_file {
        mktemp --suffix .xml
    } else {
        ""
    }
    let report_args = if ($result_xml | is-not-empty) {
        [--result-file $result_xml --result-format junit]
    } else {
        []
    }

    let rc = (
        try {
            (
                ^nix-fast-build
                --flake $flake_ref
                --select $select_expr
                --impure
                --skip-cached
                --no-nom
                --debug
                --eval-workers 2
                --option show-trace true
                --option accept-flake-config true
                ...$extra
                ...$report_args
                ...$rest
            )
            0
        } catch {
            $env.LAST_EXIT_CODE
        }
    )

    if $rc != 0 and ($result_xml | is-not-empty) {
        let title = $"CIX Build \(($sys)\)"
        let repo_root = $env.GITHUB_WORKSPACE? | default (pwd)
        let xml_text = if ($result_xml | path exists) { open --raw $result_xml } else { "" }
        rm --force $result_xml
        if ($xml_text | str trim | is-not-empty) {
            let report = (
                parse-junit-report $xml_text $title --repo-root $repo_root --exit-code $rc
            )
            for ann in $report.annotations {
                print $ann
            }
        } else {
            print (format-annotation $title $"Command exited with code ($rc)")
        }
        exit $rc
    }
    if ($result_xml | is-not-empty) {
        rm --force $result_xml
    }
    if $rc != 0 {
        exit $rc
    }
}
