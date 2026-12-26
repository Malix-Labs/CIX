use std/assert
use ../scripts/cix-run.nu resolve-impure-env
use ../scripts/cix-plan.nu [filter-systems build-matrix]

# 1. resolve-impure-env: NAME, NAME:SOURCE, NAME=VALUE, tabs, multiline, unset env
with-env { GITHUB_TOKEN: "tok1" } {
  let res = (resolve-impure-env "GITHUB_TOKEN\tNODE_AUTH_TOKEN:GITHUB_TOKEN\nNPM_CONFIG_REGISTRY=https://npm.pkg.github.com MISSING EMPTY=")
  assert equal $res [
    "GITHUB_TOKEN=tok1"
    "NODE_AUTH_TOKEN=tok1"
    "NPM_CONFIG_REGISTRY=https://npm.pkg.github.com"
  ]
}
assert equal (resolve-impure-env "") []

# Error cases for resolve-impure-env
for bad in ["=val", ":GITHUB_TOKEN", "NODE_AUTH_TOKEN:"] {
    let failed = try {
        resolve-impure-env $bad | ignore
        false
    } catch {
        true
    }
    assert $failed $"expected resolve-impure-env to fail on ($bad)"
}

# Reject env values containing spaces or newlines
for bad_val in ["hello world", "line1\nline2", "tab\there"] {
    with-env { BAD_SECRET: $bad_val } {
    let failed = try {
      resolve-impure-env "BAD_SECRET" | ignore
      false
    } catch {
      true
    }
    assert $failed $"expected resolve-impure-env to fail on whitespace value"
  }
}

# 2. filter-systems
assert equal (
    filter-systems ["x86_64-linux" "aarch64-linux" "aarch64-darwin" "x86_64-linux"] ""
) [
    "aarch64-darwin"
    "aarch64-linux"
    "x86_64-linux"
]
assert equal (
    filter-systems ["x86_64-linux" "aarch64-linux" "aarch64-darwin"] " x86_64-linux , aarch64-darwin "
) [
    "aarch64-darwin"
    "x86_64-linux"
]

# 3. build-matrix: defaults, overrides, disabling with false/null, skipping unmapped
assert equal (
    build-matrix ["aarch64-linux" "x86_64-linux"] ""
) {
    include: [
        {system: "aarch64-linux", "runs-on": "ubuntu-26.04-arm"}
        {system: "x86_64-linux", "runs-on": "ubuntu-latest"}
    ]
}
assert equal (
    build-matrix ["aarch64-darwin" "riscv64-linux" "x86_64-linux" "aarch64-linux"] '{"x86_64-linux": "self-hosted", "aarch64-darwin": false, "aarch64-linux": null}'
) {
    include: [
        {system: "x86_64-linux", "runs-on": "self-hosted"}
    ]
}

print "All CIX unit tests passed."
