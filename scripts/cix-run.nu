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

export def resolve-target [target: string] {
    if ($target | path exists) and (($target | path type) == "dir") {
        $target | path expand
    } else {
        $target
    }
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

    if ($impure_pairs | is-not-empty) {
        let line = $"extra-impure-env = ($impure_pairs | str join ' ')"
        $env.NIX_CONFIG = ([$env.NIX_CONFIG? $line] | where { is-not-empty } | str join "\n")
    }

    if $check {
        nix flake check --accept-flake-config $flake_ref ...$rest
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

    (nix-fast-build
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
    ...$rest)
}
