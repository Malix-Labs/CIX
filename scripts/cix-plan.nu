def main [
  target: string = "."
  --paths: string = ""
  --systems: string = ""
] {
  let is_dir = ($target | path exists) and (($target | path type) == "dir")
  let flake_ref = if $is_dir {
    $"path:($target | path expand)"
  } else {
    $target
  }

  let extra_features = if $is_dir and ($target | path join "flake.nix" | path exists) {
    $env.CIX_FLAKE_NIX = ($target | path expand | path join "flake.nix")
    (
      nix eval --impure --raw --expr '
        let
          f = import (builtins.getEnv "CIX_FLAKE_NIX");
          c = f.nixConfig or {};
          toList = v: if builtins.isList v then v else builtins.filter (x: builtins.isString x && x != "") (builtins.split "[[:space:]]+" v);
        in
        builtins.concatStringsSep " " ((toList (c.extra-experimental-features or [])) ++ (toList (c.experimental-features or [])))
      ' | complete | get stdout | str trim
    )
  } else {
    ""
  }

  $env.CIX_FLAKE_REF = $flake_ref
  $env.CIX_PATHS_JSON = if ($paths | is-empty) { "null" } else { $paths }

  let extra_args = if ($extra_features | is-empty) {
    []
  } else {
    [--extra-experimental-features $extra_features]
  }

  let raw = (nix eval --impure --json --option accept-flake-config true ...$extra_args --file $env.CIX_PLAN_NIX | from json)
  let filtered = if ($systems | is-empty) {
    $raw
  } else {
    let allowed = ($systems | split row "," | each { str trim } | where { is-not-empty })
    $raw | where { |s| $s in $allowed }
  }

  $filtered | sort | to json --raw
}
