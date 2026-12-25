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
          error make { msg: $"Invalid impure-env entry \(missing name\): ($entry)" }
        }
        if ($parts.1 | is-not-empty) { $"($parts.0)=($parts.1)" }
      } else {
        let parts = if ($entry | str contains ":") {
          $entry | split row -n 2 ":"
        } else {
          [$entry $entry]
        }
        if ($parts.0 | is-empty) or ($parts.1 | is-empty) {
          error make { msg: $"Invalid impure-env entry: ($entry)" }
        }
        let val = $env | get -o $parts.1
        if ($val | is-not-empty) {
          if ($val =~ '\s') {
            error make { msg: $"Invalid impure-env value for ($parts.0): values cannot contain whitespace or newlines" }
          }
          $"($parts.0)=($val)"
        }
      }
    }
    | compact
  )
}

def register-hestia-outputs [result_file: string, hestia_bin: string, hestia_socket: string] {
    if ($result_file | path exists) and ((ls $result_file | get 0.size) > 0b) {
        let output_paths = (
            open $result_file
            | where {|row| $row.type == "BUILD" and $row.success }
            | get -o outputs
            | compact
            | each {|o| $o | values }
            | flatten
            | where { is-not-empty }
            | uniq
        )
        if ($output_paths | is-not-empty) {
            ^$hestia_bin hook --socket $hestia_socket ...$output_paths
        }
    }
    rm -f $result_file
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
    let impure_pairs = (resolve-impure-env $impure_env)

    if ($impure_pairs | is-not-empty) {
        let line = $"extra-impure-env = ($impure_pairs | str join ' ')"
        $env.NIX_CONFIG = ([$env.NIX_CONFIG? $line] | where { is-not-empty } | str join "\n")
    }

    if $check {
        nix flake check --accept-flake-config $target ...$rest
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
    let hestia_bin = $env.HESTIA_BIN? | default ""
    let hestia_socket = $env.HESTIA_SOCKET? | default ""
    let register_outputs = (not $dry_run) and (($env.HESTIA_NO_HOOK? | default "") == "true") and ($hestia_bin | is-not-empty) and ($hestia_socket | is-not-empty)
    let result_file = if $register_outputs {
        mktemp --tmpdir cix-results.XXXXXX.json
    } else {
        ""
    }
    let extra = if $dry_run {
        [--dry-run]
    } else if $register_outputs {
        [--result-file $result_file --result-format json]
    } else {
        []
    }

    let build_err = try {
        (nix-fast-build
        --flake $target
        --select $select_expr
        --impure
        --skip-cached
        --no-nom
        --debug
        --eval-workers 2
        --option show-trace true
        --option accept-flake-config true
        ...$extra
        ...$rest)
        null
    } catch {|err| $err }

    if $register_outputs {
        register-hestia-outputs $result_file $hestia_bin $hestia_socket
    }

    if $build_err != null {
        error make {msg: $build_err.msg}
    }
}
