def main [
  target: string = "."
  --system: string = ""
  --paths: string = ""
  --impure-env: string = "GITHUB_TOKEN"
  --dry-run
  --check
] {
  let impure_pairs = (
    $impure_env
    | str trim
    | lines
    | each { split row ' ' }
    | flatten
    | where {|entry| not ($entry | is-empty) }
    | each {|entry|
      match $entry {
        _ if ($entry | str contains "=") => {
          let parts = ($entry | split row -n 2 "=")
          if ($parts.0 | is-empty) {
            error make { msg: $"Invalid impure-env entry \(missing name\): ($entry)" }
          }
          if not ($parts.1 | is-empty) { $"($parts.0)=($parts.1)" }
        }
        _ => {
          let parts = match $entry {
            _ if ($entry | str contains ":") => ($entry | split row -n 2 ":")
            _ => [$entry $entry]
          }
          if ($parts.0 | is-empty) or ($parts.1 | is-empty) {
            error make { msg: $"Invalid impure-env entry: ($entry)" }
          }
          let val = ($env | get -o $parts.1 | default "")
          if not ($val | is-empty) { $"($parts.0)=($val)" }
        }
      }
    }
    | compact
  )

  if not ($impure_pairs | is-empty) {
    let line = $"impure-env = ($impure_pairs | str join ' ')"
    let existing = ($env | get -o NIX_CONFIG | default "")
    $env.NIX_CONFIG = if ($existing | is-empty) { $line } else { $"($existing)\n($line)" }
  }

  if $check {
    nix flake check --accept-flake-config $target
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
    --flake $target
    --select $select_expr
    --impure
    --skip-cached
    --no-nom
    --debug
    --eval-workers 2
    --option show-trace true
    --option accept-flake-config true
    ...$extra)
}
