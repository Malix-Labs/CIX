use std/assert
use ../scripts/cix-run.nu [resolve-impure-env resolve-target]
use ../scripts/cix-plan.nu [filter-systems build-matrix]
use ../scripts/ci-report.nu [format-annotation normalize-repo-path parse-junit-report parse-nix-json-events]

# 1. resolve-impure-env: NAME, NAME:SOURCE, NAME=VALUE, tabs, multiline, unset env
with-env {GITHUB_TOKEN: "tok1"} {
    let res = (
        resolve-impure-env "GITHUB_TOKEN\tNODE_AUTH_TOKEN:GITHUB_TOKEN\nNPM_CONFIG_REGISTRY=https://npm.pkg.github.com MISSING EMPTY="
    )
    assert equal $res [
        "GITHUB_TOKEN=tok1"
        "NODE_AUTH_TOKEN=tok1"
        "NPM_CONFIG_REGISTRY=https://npm.pkg.github.com"
    ]
}
assert equal (resolve-impure-env "") []

# Error cases for resolve-impure-env
for bad in ["=val" ":GITHUB_TOKEN" "NODE_AUTH_TOKEN:"] {
    let failed = try {
        resolve-impure-env $bad | ignore
        false
    } catch {
        true
    }
    assert $failed $"expected resolve-impure-env to fail on ($bad)"
}

# Reject env values containing spaces or newlines
for bad_val in ["hello world" "line1\nline2" "tab\there"] {
    with-env {BAD_SECRET: $bad_val} {
        let failed = try {
            resolve-impure-env "BAD_SECRET" | ignore
            false
        } catch {
            true
        }
        assert $failed "expected resolve-impure-env to fail on whitespace value"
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

# 4. resolve-target: expands local directories to absolute paths, leaves remote flake refs untouched
assert ((resolve-target ".") | str starts-with "/")
assert ((resolve-target "scripts") | str starts-with "/")
assert equal (resolve-target "github:Malix-Labs/CIX") "github:Malix-Labs/CIX"

# 5. ci-report: format-annotation & normalize-repo-path
assert equal (
    format-annotation "CIX Check" "100% failed: a,b" --file "flake.nix" --line 15 --col 21
) "::error file=flake.nix,line=15,col=21,title=CIX Check::100%25 failed: a,b"
assert equal (
    normalize-repo-path "/nix/store/hb8g2azlj33iwdw0yzm1fgk5gv35y9dw-source/cix-fixtures/eval-error/flake.nix:15:21"
) "cix-fixtures/eval-error/flake.nix"
assert equal (
    normalize-repo-path "/home/runner/work/repo/repo/flake.nix:10:5" "/home/runner/work/repo/repo"
) "flake.nix"
assert equal (normalize-repo-path "«nix-internal»/derivation-internal.nix:38:12") ""
assert equal (
    normalize-repo-path "/nix/store/4pfn6lirlas4j97dirdkkarwf8rkhs8n-nixpkgs/lib/trivial.nix:1131:8"
) ""

# 6. parse-nix-json-events: structured Nix `--log-format internal-json` reporting
# 6a. Eval error with inline file/line/col
let eval_events = [
    {
        action: "msg"
        level: 0
        msg: "❌ \u{1b}[31;1mchecks.x86_64-linux.broken-check\u{1b}[0m"
    }
    {
        action: "msg"
        level: 0
        file: "/repo/cix-fixtures/eval-error/flake.nix:15:21"
        line: 15
        column: 21
        raw_msg: "attribute '\u{1b}[35;1mdoesNotExist\u{1b}[0m' missing"
        msg: "error:\n  … while calling 'level3'\n  error: attribute 'doesNotExist' missing"
    }
]

let r_eval = (parse-nix-json-events $eval_events "CIX Check" --repo-root "/repo" --exit-code 1)
assert equal $r_eval.annotations [
    "::error file=cix-fixtures/eval-error/flake.nix,line=15,col=21,title=CIX Check — checks.x86_64-linux.broken-check::error: attribute 'doesNotExist' missing"
]
assert (
    $r_eval.summary
    | str contains "- **Failed target**: `checks.x86_64-linux.broken-check`"
)
assert (
    $r_eval.summary
    | str contains "- **Error**: error: attribute 'doesNotExist' missing"
)

# 6b. Mixed multi-check failure (unit-tests + pre-commit multi-hook)
let mixed_events = [
    {action: "msg", level: 0, msg: "❌ checks.x86_64-linux.unit-tests"}
    {
        action: "msg"
        level: 0
        raw_msg: "Cannot build '/nix/store/aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa-unit-tests.drv'.\nReason: builder failed with exit code 1.\nLast 2 log lines:\n> test_matrix ... FAILED\n> AssertionError: expected status 200, got 500\nFor full logs, run:"
        msg: "error: Cannot build ..."
    }
    {action: "msg", level: 0, msg: "❌ checks.x86_64-linux.pre-commit"}
    {
        action: "msg"
        level: 0
        raw_msg: "Cannot build '/nix/store/bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb-pre-commit-run.drv'.\nReason: builder failed with exit code 1.\nLast 9 log lines:\n> - hook id: flake-checker\n> - exit code: 1\n>   >>> Outdated Nixpkgs dependencies\n>   > The nixpkgs-stable input is 34 days old\n> - hook id: rumdl\n> - exit code: 1\n>   docs/README.md:12:1: [MD013] Line too long\n> - hook id: nufmt\n> - files were modified by this hook\nFor full logs, run:"
        msg: "error: Cannot build ..."
    }
]

let r_mixed = (parse-nix-json-events $mixed_events "CIX Check" --exit-code 1)
assert equal $r_mixed.annotations [
    "::error title=CIX Check::Failed targets: checks.x86_64-linux.unit-tests, checks.x86_64-linux.pre-commit"
    "::error title=CIX Check::unit-tests: AssertionError: expected status 200, got 500"
    "::error title=CIX Check::flake-checker: The nixpkgs-stable input is 34 days old"
    "::error title=CIX Check::rumdl: docs/README.md:12:1: [MD013] Line too long"
    "::error title=CIX Check::nufmt: files were modified by this hook"
]
assert (
    $r_mixed.summary
    | str contains "`unit-tests`: AssertionError: expected status 200, got 500"
)
assert (
    $r_mixed.summary
    | str contains "`rumdl`: docs/README.md:12:1: [MD013] Line too long"
)

# 6c. Chained build failure with Determinate Nix `Reason: 1 dependency failed.`
let chain_events = [
    {
        action: "msg"
        level: 0
        raw_msg: "Cannot build '/nix/store/aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa-leaf-lib.drv'.\nReason: builder failed with exit code 1.\nLast 3 log lines:\n> \u{1b}[1;31merror[E0308]\u{1b}[0m: mismatched types in src/lib.rs:42:9\n> ```rust\n> ```\nFor full logs, run:"
        msg: "error: Cannot build ..."
    }
    {
        action: "msg"
        level: 0
        raw_msg: "Cannot build '/nix/store/bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb-top-app.drv'.\nReason: 1 dependency failed."
        msg: "error: Cannot build ..."
    }
]

let r_chain = (parse-nix-json-events $chain_events "CIX Check" --exit-code 1)
assert equal $r_chain.annotations [
    "::error title=CIX Check — leaf-lib::error[E0308]: mismatched types in src/lib.rs:42:9"
]
assert ($r_chain.summary | str contains "- **Failure chain**: `leaf-lib` → `top-app`")
assert ($r_chain.summary | str contains "````text")

# 6d. Silent failure falls back to Nix `Reason:`
let silent_events = [
    {action: "msg", level: 0, msg: "❌ checks.x86_64-linux.mystery"}
    {
        action: "msg"
        level: 0
        raw_msg: "Cannot build '/nix/store/aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa-mystery.drv'.\nReason: builder failed with exit code 42.\nLast 1 log lines:\n> something unexpected happened\nFor full logs, run:"
        msg: "error: Cannot build ..."
    }
]

let r_silent = (parse-nix-json-events $silent_events "CIX Check" --exit-code 1)
assert equal $r_silent.annotations [
    "::error title=CIX Check — checks.x86_64-linux.mystery::builder failed with exit code 42"
]

# 7. parse-junit-report: structured nix-fast-build JUnit XML reporting
# 7a. Chained builds + multiple failing attrs (deduped leaf-lib across top-check and top)
let junit_build = r#'<testsuites><testsuite name="/abs/flake#" tests="3" failures="3" skipped="0">
  <testcase classname="Build" name="&quot;checks.x86_64-linux.top-check&quot;" time="0.2">
    <failure message="build exited with 1" type="BuildFailure">error: Cannot build '/nix/store/aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa-leaf-lib.drv'.
       Reason: builder failed with exit code 1.
       Last 2 log lines:
       &gt; error[E0308]: mismatched types in src/lib.rs:42:9
       &gt; ```rust
       For full logs, run:
error: Cannot build '/nix/store/bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb-top-check.drv'.
       Reason: 1 dependency failed.</failure>
  </testcase>
  <testcase classname="Build" name="&quot;packages.x86_64-linux.other-fail&quot;" time="0.2">
    <failure message="build exited with 1" type="BuildFailure">error: Cannot build '/nix/store/cccccccccccccccccccccccccccccccc-other-tool.drv'.
       Reason: builder failed with exit code 1.
       Last 1 log lines:
       &gt; ERROR: config validation failed: expected int, got string
       For full logs, run:</failure>
  </testcase>
  <testcase classname="Build" name="&quot;packages.x86_64-linux.top&quot;" time="0.3">
    <failure message="build exited with 1" type="BuildFailure">error: Cannot build '/nix/store/dddddddddddddddddddddddddddddddd-leaf-lib.drv'.
       Reason: builder failed with exit code 1.
       Last 1 log lines:
       &gt; error[E0308]: mismatched types in src/lib.rs:42:9
       For full logs, run:
error: Cannot build '/nix/store/eeeeeeeeeeeeeeeeeeeeeeeeeeeeeeee-top-app.drv'.
       Reason: 1 dependency failed.</failure>
  </testcase>
</testsuite></testsuites>'#

let r_jb = (parse-junit-report $junit_build "CIX Build (x86_64-linux)" --exit-code 1)
assert equal $r_jb [
    "::error title=CIX Build (x86_64-linux)::Failed targets: checks.x86_64-linux.top-check, packages.x86_64-linux.other-fail, packages.x86_64-linux.top"
    "::error title=CIX Build (x86_64-linux)::leaf-lib: error[E0308]: mismatched types in src/lib.rs:42:9"
    "::error title=CIX Build (x86_64-linux)::other-tool: ERROR: config validation failed: expected int, got string"
]

# 7b. Eval failure in JUnit XML extracts inline file/line/col from `-source/` trace
let junit_eval = r#'<testsuites><testsuite name="/abs/flake#" tests="2" failures="2" skipped="0">
  <testcase classname="Eval" name="&quot;checks.x86_64-linux.broken-check&quot;" time="0.0">
    <failure message="error: eval" type="BuildFailure">error:
       … while calling 'level3'
       error: attribute 'doesNotExist' missing
       at /nix/store/hb8g2azlj33iwdw0yzm1fgk5gv35y9dw-source/cix-fixtures/eval-error/flake.nix:15:21:</failure>
  </testcase>
  <testcase classname="Eval" name="&quot;packages.x86_64-linux.broken&quot;" time="0.0">
    <failure message="error: eval" type="BuildFailure">error:
       error: attribute 'doesNotExist' missing
       at /nix/store/hb8g2azlj33iwdw0yzm1fgk5gv35y9dw-source/cix-fixtures/eval-error/flake.nix:15:21:</failure>
  </testcase>
</testsuite></testsuites>'#

let r_je = (parse-junit-report $junit_eval "CIX Build (x86_64-linux)" --exit-code 1)
assert equal $r_je [
    "::error title=CIX Build (x86_64-linux)::Failed targets: checks.x86_64-linux.broken-check, packages.x86_64-linux.broken"
    "::error file=cix-fixtures/eval-error/flake.nix,line=15,col=21,title=CIX Build (x86_64-linux)::error: attribute 'doesNotExist' missing"
]

# 7c. Build failure where leaf logs were evicted (only `Reason: N dependencies failed.` survived)
let junit_evicted = r#'<testsuites><testsuite name=".#" tests="1" failures="1" skipped="0">
  <testcase classname="Build" name="&quot;nixosConfigurations.malix-legion-nixos&quot;" time="16756.0">
    <failure message="build exited with 1" type="BuildFailure">error: Cannot build '/nix/store/k5r548qlx00cld5gw6sy1i8w73y94imw-nixos-system-malix-legion-nixos.drv'.
       Reason: 2 dependencies failed.</failure>
  </testcase>
</testsuite></testsuites>'#

let r_evicted = (parse-junit-report $junit_evicted "CIX Build (x86_64-linux)" --exit-code 1)
assert equal $r_evicted [
    "::error title=CIX Build (x86_64-linux) — nixosConfigurations.malix-legion-nixos::2 dependencies failed"
]

print "All CIX unit tests passed."
