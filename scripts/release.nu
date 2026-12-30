# Bump version, update CHANGELOG.md, push tag, and publish a release.
#
# Respects `templateNix.release.enable` (exits 0 if disabled).
# Uses local `cog.toml` if present, otherwise falls back to `packages.<system>.cog-config`.
# Run locally with `nix run .#release -- --dry-run` (or `nix run github:Malix-Labs/CIX#release`).
def detect-default-branch [] {
    let sym = git symbolic-ref --quiet --short refs/remotes/origin/HEAD | complete
    if $sym.exit_code == 0 {
        return ($sym.stdout | str trim | str replace --regex '^origin/' '')
    }
    let cur = git branch --show-current | complete
    if $cur.exit_code == 0 and ($cur.stdout | str trim | is-not-empty) {
        return ($cur.stdout | str trim)
    }
    error make {msg: "Could not determine target branch to push."}
}

def write-output [key: string, value: string] {
    if ($env.GITHUB_OUTPUT? | default "" | is-not-empty) {
        $"($key)=($value)\n" | save --append $env.GITHUB_OUTPUT
    }
}

def main [--dry-run] {
    let sys = nix eval --raw --impure --expr builtins.currentSystem | str trim
    let enabled = (
        nix eval --json $".#packages.($sys)" --apply 'p: p ? cog-config' | complete
    )
    if $enabled.exit_code != 0 or ($enabled.stdout | str trim) != "true" {
        print "Releases disabled (set templateNix.release.enable = true in flake.nix); skipping."
        write-output "released" "false"
        write-output "tag" ""
        return
    }

    let cog_args = if ("cog.toml" | path exists) {
        []
    } else {
        let cfg = (
            nix build --no-link --print-out-paths $".#packages.($sys).cog-config" | str trim
        )
        ["--config" $cfg]
    }

    let check = cog ...$cog_args bump --auto --dry-run | complete
    if $check.exit_code != 0 {
        print "No releasable commits since latest tag; skipping release."
        write-output "released" "false"
        write-output "tag" ""
        return
    }

    if $dry_run {
        print ($check.stdout | str trim)
        return
    }

    let prev_tag = git describe --tags --abbrev=0 | complete
    let prev = if $prev_tag.exit_code == 0 {
        $prev_tag.stdout | str trim
    } else {
        ""
    }

    cog ...$cog_args bump --auto --skip-ci
    let next_tag = git describe --tags --abbrev=0 | complete
    if $next_tag.exit_code != 0 {
        print "No tag found after cog bump; skipping release."
        write-output "released" "false"
        write-output "tag" ""
        return
    }
    let tag = $next_tag.stdout | str trim
    if $tag == $prev {
        print $"No new tag created \(still ($tag)\); skipping release."
        write-output "released" "false"
        write-output "tag" ""
        return
    }

    let branch = detect-default-branch
    git push --atomic origin $"HEAD:($branch)" $tag

    # Forge-specific step: replace with the target forge CLI when migrating off GitHub.
    let notes = (mktemp --suffix .md)
    try {
        git-cliff --latest --strip header | save --force $notes
        gh release create $tag --notes-file $notes
    } catch {|err|
        rm --force $notes
        error make {msg: $err.msg}
    }
    rm --force $notes
    write-output "released" "true"
    write-output "tag" $tag
}
