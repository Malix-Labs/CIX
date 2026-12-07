def main [
  target: string = "."
  --paths: string = ""
  --systems: string = ""
] {
  let flake_ref = if ($target | path exists) and (($target | path type) == "dir") {
    $"path:($target | path expand)"
  } else {
    $target
  }

  $env.CIX_FLAKE_REF = $flake_ref
  $env.CIX_PATHS_JSON = if ($paths | is-empty) { "null" } else { $paths }

  let raw = (nix eval --impure --json --option accept-flake-config true --file $env.CIX_PLAN_NIX | from json)
  let filtered = if ($systems | is-empty) {
    $raw
  } else {
    let allowed = ($systems | split row "," | each { str trim } | where { is-not-empty })
    $raw | where { |s| $s in $allowed }
  }

  $filtered | sort | to json --raw
}
