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

# 3. load-secret-env bash script from .github/actions/load-secret-env/action.yml
let script = (open .github/actions/load-secret-env/action.yml | get runs.steps.0.run)
let tmp = (mktemp -d)
let gh_env = ($tmp | path join "github_env")
let gh_out = ($tmp | path join "github_output")
"" | save -f $gh_env
"" | save -f $gh_out

let ok = (with-env {
  GITHUB_ENV: $gh_env
  GITHUB_OUTPUT: $gh_out
  CIX_SECRETS_ENV: "# comment\n\nNODE_AUTH_TOKEN=tok=with=eq\r\nEMPTY_VAR=\r\nNPM_TOKEN=tok2"
} {
  bash -e -c $script | complete
})
assert equal $ok.exit_code 0
assert ($ok.stdout | str contains "::add-mask::tok=with=eq")
assert ($ok.stdout | str contains "::add-mask::tok2")
assert not ($ok.stdout | str contains "EMPTY_VAR")
assert not ((open --raw $gh_env) | str contains "\r")
assert ((open --raw $gh_env) | str contains "NODE_AUTH_TOKEN=tok=with=eq\n")
assert ((open --raw $gh_env) | str contains "NPM_TOKEN=tok2\n")
assert equal ((open --raw $gh_out) | str trim) "keys=NODE_AUTH_TOKEN NPM_TOKEN"

# Error cases for load-secret-env
for bad_env in ["=val", "MISSING_EQUALS"] {
  let bad_res = (with-env {
    GITHUB_ENV: $gh_env
    GITHUB_OUTPUT: $gh_out
    CIX_SECRETS_ENV: $bad_env
  } {
    bash -e -c $script | complete
  })
  assert ($bad_res.exit_code != 0) $"expected load-secret-env to fail on ($bad_env)"
}

rm -rf $tmp
print "All CIX unit tests passed."
