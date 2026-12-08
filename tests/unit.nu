use std/assert

use ../scripts/cix-run.nu resolve-impure-env
use ../scripts/cix-plan.nu filter-systems

# 1. resolve-impure-env: NAME, NAME:SOURCE, NAME=VALUE, multiline, unset env
with-env { GITHUB_TOKEN: "tok1" } {
  let res = (resolve-impure-env "GITHUB_TOKEN NODE_AUTH_TOKEN:GITHUB_TOKEN\nNPM_CONFIG_REGISTRY=https://npm.pkg.github.com MISSING EMPTY=")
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

# 2. filter-systems
assert equal (filter-systems ["x86_64-linux" "aarch64-linux" "aarch64-darwin"] "") [
  "aarch64-darwin"
  "aarch64-linux"
  "x86_64-linux"
]
assert equal (filter-systems ["x86_64-linux" "aarch64-linux" "aarch64-darwin"] " x86_64-linux , aarch64-darwin ") [
  "aarch64-darwin"
  "x86_64-linux"
]

print "All CIX unit tests passed."
