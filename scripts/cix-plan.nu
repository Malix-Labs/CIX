const DEFAULT_RUNNERS = {
    "x86_64-linux": "ubuntu-latest"
    "aarch64-linux": "ubuntu-26.04-arm"
    "aarch64-darwin": "macos-latest"
}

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

export def build-matrix [systems: list<string>, runner_overrides: string = "{}"] {
    let overrides = if ($runner_overrides | str trim | is-empty) {
        {}
    } else {
        $runner_overrides | from json
    }
    let runners = $DEFAULT_RUNNERS | merge $overrides

    let skipped = (
        $systems | where {|sys|
            let r = $runners | get -o $sys
            ($r == null) or ($r == false)
        }
    )
    if ($skipped | is-not-empty) {
        print --stderr $"Skipping systems without runner mapping: ($skipped | str join ', ')"
    }

    let include = (
        $systems
        | where {|sys|
            let r = $runners | get -o $sys
            ($r != null) and ($r != false)
        }
        | each {|sys|
            {system: $sys, "runs-on": ($runners | get $sys)}
        }
    )
    {include: $include}
}

def main [
    target: string = "."
    --paths: string = ""
    --systems: string = ""
    --matrix
    --runner-overrides: string = "{}"
] {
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
    let filtered = (filter-systems $raw $systems)
    if $matrix {
        build-matrix $filtered $runner_overrides | to json --raw
    } else {
        $filtered | to json --raw
    }
}
