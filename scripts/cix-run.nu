def main [
  target: string = "."
  --system: string = ""
  --paths: string = ""
  --dry-run
] {
  let sys = if ($system | is-empty) {
    (nix config show system | str trim)
  } else {
    $system
  }

  $env.CIX_SYSTEM = $sys
  $env.CIX_PATHS_JSON = if ($paths | is-empty) { "null" } else { $paths }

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
