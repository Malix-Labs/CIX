export def filter-systems [raw: list<string>, systems: string] {
    let filtered = if ($systems | is-empty) {
        $raw
    } else {
        let allowed = (
            $systems
            | split row ","
            | each { str trim }
            | where { is-not-empty }
        )
        $raw | where {|s| $s in $allowed }
    }
    $filtered | uniq | sort
}

def main [target: string = ".", --paths: string = "", --systems: string = ""] {
    let is_dir = ($target | path exists) and (($target | path type) == "dir")
    let abs_dir = if $is_dir {
        $target | path expand
    } else {
        ""
    }
    let flake_ref = if $is_dir { $"path:($abs_dir)" } else { $target }

    let extra_features = if $is_dir and ($abs_dir | path join "flake.nix" | path exists) {
        $env.CIX_FLAKE_NIX = ($abs_dir | path join "flake.nix")
        $env.CIX_NIX_CONFIG_ATTRS = "extra-experimental-features experimental-features"
        (nix eval --impure --raw --file $env.CIX_NIX_CONFIG_NIX | str trim)
    } else {
        ""
    }

    $env.CIX_FLAKE_REF = $flake_ref
    $env.CIX_PATHS_JSON = $paths

    let extra_args = if ($extra_features | is-empty) {
        []
    } else {
        [--extra-experimental-features $extra_features]
    }

    let raw = (
        nix eval --impure --json --option accept-flake-config true ...$extra_args --file $env.CIX_PLAN_NIX
        | from json
    )
    filter-systems $raw $systems | to json --raw
}
