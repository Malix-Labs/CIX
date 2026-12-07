def main [
  target: string = "."
  --system: string = ""
  --paths: string = ""
  --impure-env: string = "GITHUB_TOKEN"
  --dry-run
] {
  let sys = if ($system | is-empty) {
    (nix config show system | str trim)
  } else {
    $system
  }

  $env.CIX_SYSTEM = $sys
  $env.CIX_PATHS_JSON = if ($paths | is-empty) { "null" } else { $paths }

  let impure_pairs = (
    $impure_env
    | str trim
    | split row -r '\s+'
    | where {|name| not ($name | is-empty) }
    | each {|name|
      let val = ($env | get -o $name | default "")
      if ($val | is-empty) { null } else { $"($name)=($val)" }
    }
    | compact
  )

  if not ($impure_pairs | is-empty) {
    let line = $"impure-env = ($impure_pairs | str join ' ')"
    let existing = ($env | get -o NIX_CONFIG | default "")
    $env.NIX_CONFIG = if ($existing | is-empty) { $line } else { $"($existing)\n($line)" }
  }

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
