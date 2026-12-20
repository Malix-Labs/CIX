# Bump version, update CHANGELOG.md, push tag, and publish a release.
#
# Run locally with `nix develop --command nu scripts/release.nu --dry-run`.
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

    cog bump --auto --skip-ci
    let tag = git describe --tags --abbrev=0 | str trim
    git push origin HEAD:main --follow-tags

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
