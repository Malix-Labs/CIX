# Bump version, update CHANGELOG.md, push tag, and publish a release.
#
# Run locally with `nix run .#release -- --dry-run`.
def main [--dry-run] {
    let check = cog bump --auto --dry-run | complete
    if $check.exit_code != 0 {
        print "No releasable commits since latest tag; skipping release."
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

    cog bump --auto --skip-ci
    let next_tag = git describe --tags --abbrev=0 | complete
    if $next_tag.exit_code != 0 {
        print "No tag found after cog bump; skipping release."
        return
    }
    let tag = $next_tag.stdout | str trim
    if $tag == $prev {
        print $"No new tag created \(still ($tag)\); skipping release."
        return
    }
    git push origin HEAD:main $tag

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
}
