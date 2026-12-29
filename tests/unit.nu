use std/assert
use ../scripts/cix-run.nu [resolve-impure-env resolve-target]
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

# 4. run-with-summary.sh: agnostic Nix failure reporting
def run-summary-case [title: string, output: string, exit_code: int] {
    let summary_file = (mktemp)
    let input_file = (mktemp)
    $output | save --force $input_file
    let res = (
        with-env {GITHUB_STEP_SUMMARY: $summary_file} {
            ^bash .github/scripts/run-with-summary.sh $title bash -c $"cat '($input_file)'; exit ($exit_code)"
            | complete
        }
    )
    let summary = (open --raw $summary_file)
    rm --force $summary_file $input_file
    let annotations = (
        $res.stdout
        | lines
        | where {|l| $l | str starts-with "::error " }
    )
    {exit_code: $res.exit_code, annotations: $annotations, summary: $summary}
}

# 4a. Success exits 0 with no annotations and empty summary
let ok = (run-summary-case "CIX Check" "all good\n" 0)
assert equal $ok.exit_code 0
assert equal $ok.annotations []
assert equal $ok.summary ""

# 4b. nix flake check + pre-commit hook failure (single combined annotation, no copying noise, no duplicate Cannot build)
let check_out = "copying path '/nix/store/aaaa-foo' from 'https://cache.nixos.org'...
❌ checks.x86_64-linux.pre-commit
error: Cannot build '/nix/store/aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa-pre-commit-run.drv'.
       Reason: builder failed with exit code 1.
       Last 8 log lines:
       > Running: $ prek run --all-files
       > flake-checker............................................................Failed
       > - hook id: flake-checker
       > - exit code: 1
       >
       >   >>> Outdated Nixpkgs dependencies
       >   > The nixpkgs-stable input is 34 days old
       > statix...................................................................Passed
       For full logs, run:
         nix log /nix/store/aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa-pre-commit-run.drv
"

let r_check = (run-summary-case "CIX Check" $check_out 1)
assert equal $r_check.exit_code 1
assert equal $r_check.annotations [
    "::error title=CIX Check — checks.x86_64-linux.pre-commit::flake-checker: The nixpkgs-stable input is 34 days old"
]
assert (
    $r_check.summary
    | str contains "- **Failed target**: `checks.x86_64-linux.pre-commit`"
)
assert (
    $r_check.summary
    | str contains "- **Failed hook**: `flake-checker`: The nixpkgs-stable input is 34 days old"
)
assert (not ($r_check.summary | str contains "Failure chain"))
assert (not ($r_check.summary | str contains "copying path"))

# 4c. Multiple failing hooks (agnostic diagnostic + modified files)
let multi_hooks = "❌ checks.x86_64-linux.pre-commit
error: Cannot build '/nix/store/aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa-pre-commit-run.drv'.
       Last 8 log lines:
       > - hook id: rumdl
       > - exit code: 1
       >   README.md:12:1: [MD013] Line too long
       > - hook id: nufmt
       > - files were modified by this hook
       >   1 file was formatted
       For full logs, run:
"

let r_hooks = (run-summary-case "CIX Check" $multi_hooks 1)
assert equal $r_hooks.annotations [
    "::error title=CIX Check — checks.x86_64-linux.pre-commit::rumdl: README.md:12:1: [MD013] Line too long"
    "::error title=CIX Check — checks.x86_64-linux.pre-commit::nufmt: files were modified by this hook"
]
assert ($r_hooks.summary | str contains "- **Failed hooks**:")

# 4d. Chained nix-fast-build failure (root error + derivation chain)
let chained = "error: builder for '/nix/store/aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa-bar.drv' failed with exit code 1
error: 1 dependencies of derivation '/nix/store/bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb-top.drv' failed to build
error: Cannot build '/nix/store/bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb-top.drv'.
       Last 2 log lines:
       > src/main.rs:10:5: error: mismatched types
       > aborting due to 1 previous error
       For full logs, run:
Failed attributes: packages.x86_64-linux.top
"

let r_chain = (run-summary-case "CIX Build (x86_64-linux)" $chained 1)
assert equal $r_chain.annotations [
    "::error title=CIX Build (x86_64-linux) — packages.x86_64-linux.top::src/main.rs:10:5: error: mismatched types"
]
assert (
    $r_chain.summary
    | str contains "- **Failed target**: `packages.x86_64-linux.top`"
)
assert ($r_chain.summary | str contains "- **Failure chain**: `bar` → `top`")

# 4e. Nix evaluation error (no derivation log block, filters progress/untrusted warnings)
let eval_err = "warning: ignoring untrusted flake configuration setting 'log-lines'.
Pass '--accept-flake-config' to trust it
unpacking 'github:foo/bar' into the tarball cache...
error: attribute 'missing' missing
       at /nix/store/src/flake.nix:10:5:
"

let r_eval = (run-summary-case "CIX Check" $eval_err 1)
assert equal $r_eval.annotations ["::error title=CIX Check::error: attribute 'missing' missing"]
assert ($r_eval.summary | str contains "- **Error**: error: attribute 'missing' missing")
assert (not ($r_eval.summary | str contains "unpacking"))
assert (not ($r_eval.summary | str contains "ignoring untrusted"))

# 4f. Generic unmatched failure falls back to exit code
let r_gen = (run-summary-case "CIX Build (host)" "something broke\n" 2)
assert equal $r_gen.exit_code 2
assert equal $r_gen.annotations ["::error title=CIX Build (host)::Command exited with code 2"]
assert ($r_gen.summary | str contains "- **Summary**: Command exited with code 2")

# 4g. Determinate Nix bare `error:` trace header, two-line `Reason: 1 dependency failed.`, `❌ /nix/store/...drv^out`, and nix-fast-build wrapper
let det_trace = "error:
       … while calling the 'derivationStrict' builtin
       error: unable to download 'https://cache.nixos.org/foo.narinfo': Timeout
error: Cannot build '/nix/store/aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa-leaf.drv'.
       Reason: builder failed with exit code 1.
error: Cannot build '/nix/store/bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb-top.drv'.
       Reason: 1 dependency failed.
❌ /nix/store/bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb-top.drv^out
ERROR:nix_fast_build:nix-eval-jobs exited with 1
"

let r_det = (run-summary-case "CIX Build (x86_64-linux)" $det_trace 1)
assert equal $r_det.annotations [
    "::error title=CIX Build (x86_64-linux) — leaf::error: unable to download 'https://cache.nixos.org/foo.narinfo': Timeout"
]
assert ($r_det.summary | str contains "- **Failed derivation**: `leaf`")
assert (
    $r_det.summary
    | str contains "- **Error**: error: unable to download 'https://cache.nixos.org/foo.narinfo': Timeout"
)
assert ($r_det.summary | str contains "- **Failure chain**: `leaf` → `top`")
assert (not ($r_det.summary | str contains "- **Errors**:"))

# 4h. Mixed multi-check failure (non-hook unit-tests + pre-commit hooks in separate blocks)
let mixed = "❌ checks.x86_64-linux.unit-tests
error: Cannot build '/nix/store/aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa-unit-tests.drv'.
       Reason: builder failed with exit code 1.
       Last 2 log lines:
       > test_matrix ... FAILED
       > AssertionError: expected status 200, got 500
       For full logs, run:
❌ checks.x86_64-linux.pre-commit
error: Cannot build '/nix/store/bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb-pre-commit-run.drv'.
       Reason: builder failed with exit code 1.
       Last 6 log lines:
       > - hook id: rumdl
       > - exit code: 1
       >   docs/README.md:12:1: [MD013] Line too long
       > - hook id: nufmt
       > - files were modified by this hook
       For full logs, run:
"

let r_mixed = (run-summary-case "CIX Check" $mixed 1)
assert equal $r_mixed.annotations [
    "::error title=CIX Check::Failed targets: checks.x86_64-linux.unit-tests, checks.x86_64-linux.pre-commit"
    "::error title=CIX Check::unit-tests: AssertionError: expected status 200, got 500"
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

# 4i. nix-fast-build prefixed logs + space-separated full-path Failed attributes + no duplicate summary
let nfb_out = r#'"packages.x86_64-linux.other-fail"> error: Cannot build '/nix/store/aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa-other-tool.drv'.
"packages.x86_64-linux.other-fail">        Reason: builder failed with exit code 1.
"packages.x86_64-linux.other-fail">        Last 1 log lines:
"packages.x86_64-linux.other-fail">        > ERROR: config validation failed
"packages.x86_64-linux.top"> error: Cannot build '/nix/store/bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb-leaf-lib.drv'.
"packages.x86_64-linux.top">        Reason: builder failed with exit code 1.
"packages.x86_64-linux.top">        Last 1 log lines:
"packages.x86_64-linux.top">        > error[E0308]: mismatched types
"packages.x86_64-linux.top"> error: Cannot build '/nix/store/cccccccccccccccccccccccccccccccc-top-app.drv'.
"packages.x86_64-linux.top">        Reason: 1 dependency failed.
ERROR:nix_fast_build:BUILD: 0 successes, 2 failures
ERROR:nix_fast_build:Failed attributes: /abs/flake#."packages.x86_64-linux.other-fail" /abs/flake#."packages.x86_64-linux.top"
INFO:nix_fast_build.report:CI summary written to /tmp/summary
'#

let r_nfb = (run-summary-case "CIX Build (x86_64-linux)" $nfb_out 1)
assert equal $r_nfb.annotations [
    "::error title=CIX Build (x86_64-linux)::Failed targets: packages.x86_64-linux.other-fail, packages.x86_64-linux.top"
    "::error title=CIX Build (x86_64-linux)::other-tool: ERROR: config validation failed"
    "::error title=CIX Build (x86_64-linux)::leaf-lib: error[E0308]: mismatched types"
]
assert equal $r_nfb.summary ""

# 5. resolve-target: expands local directories to absolute paths, leaves remote flake refs untouched
assert ((resolve-target ".") | str starts-with "/")
assert ((resolve-target "scripts") | str starts-with "/")
assert equal (resolve-target "github:Malix-Labs/CIX") "github:Malix-Labs/CIX"

print "All CIX unit tests passed."
