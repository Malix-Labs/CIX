# CIX

Nix-first CI tooling, composite GitHub Actions, and reusable GitHub Workflows.

## Reusable Workflows

### `build.yml`

Plans target Nix systems using `cix-plan` and builds all selected flake
outputs on matching GitHub runners (`cix-run`).

Call from another repository:

```yaml
jobs:
	build:
		permissions:
			contents: read
			actions: read
		uses: Malix-Labs/CIX/.github/workflows/build.yml@main
		secrets:
			token: ${{ secrets.GITHUB_TOKEN }}
```

#### Inputs (`build.yml`)

- `working-directory` (default `"."`): path to directory containing `flake.nix`.
- `systems` (default `""`): comma-separated Nix systems filter.
- `paths` (default `""`): JSON array of schema paths to select (empty = all).
- `runner-overrides` (default `""`): JSON map of Nix system to runner label(s),
	merged over defaults.
- `extra-conf` (default `""`): extra `nix.conf` lines passed to
	`DeterminateSystems/nix-installer-action`.
- `impure-env` (default `"GITHUB_TOKEN"`): whitespace-separated `NAME`,
	`NAME=VALUE`, or `NAME:SOURCE` entries for `impure-env`.

#### Secrets (`build.yml`)

- `token`: auth token exposed as `GITHUB_TOKEN` (used for Nix `access-tokens`,
	Hestia, and `impure-env`).
- `env`: multiline `KEY=VALUE` secret string; each value is masked, exported,
	and forwarded via `impure-env`.

#### Outputs (`build.yml`)

- `matrix`: planned GitHub Actions runner matrix JSON.

### `check.yml`

Runs `DeterminateSystems/flake-checker-action`,
`nix flake check --accept-flake-config`, and `nix-fast-build --dry-run` across
planned systems. Accepts the same inputs, secrets, and `outputs.matrix` as
`build.yml`, plus:

- `nixpkgs-keys` (default `""`): Nixpkgs inputs for `flake-checker-action`.

### `hestia-gc.yml`

Garbage-collects the `Mic92/hestia` GitHub Actions cache on schedule,
`workflow_run` completion of `Build`, `workflow_dispatch`, or `workflow_call`
(callers must grant `actions: write`).

### `release.yml`

Bumps the SemVer version with `cocogitto`, updates `CHANGELOG.md` via
`git-cliff`, pushes the commit and tag atomically, and publishes a GitHub
Release. Exposes `outputs.released` and `outputs.tag`.

Because GitHub suppresses downstream `push` workflows for tags pushed with
`GITHUB_TOKEN`, repos that deploy or publish on `v*` tags have two options:

- **Option A (GitHub App token):** pass `with.environment` containing
	`CLIENT_ID` and `USER_ID` variables plus the `PRIVATE_KEY` secret (and
	`secrets: inherit`), so tag pushes fire `on: push: tags: ['v*']` workflows
	natively.
- **Option B (no GitHub App):** chain downstream `workflow_call` jobs off
	`outputs.released` and `outputs.tag`
	(`needs: release`, `if: needs.release.outputs.released == 'true'`).

## Composite Actions

- `nix-setup` (`.github/actions/nix-setup`): optional `Nix-Reclaim`
	(`reclaim`), `nix-installer-action@v22` (`extra_conf`), optional
	`Mic92/hestia@v3` (`hestia`, default `true`), and optional `secret_env`
	(masks, exports, and returns space-separated names in `outputs.keys`).
- `cix-plan` (`.github/actions/cix-plan`): detects systems with `cix-plan` and
	builds the GitHub Actions `matrix` JSON output.
- `nix-build` (`.github/actions/nix-build`): runs `cix-run` (or `--dry-run`)
	with optional `extra_args` passed through to `nix-fast-build`.
- `nix-check` (`.github/actions/nix-check`): runs `cix-run --check`
	(`nix flake check --accept-flake-config`) with optional `extra_args`.

## CLI Apps

Exposed via `packages.<system>`:

- `cix-plan`: outputs a sorted JSON array of detected Nix systems (`--paths`,
	`--systems`).
- `cix-run`: runs `nix-fast-build` via `schemas-evaluator` (`--system`,
	`--paths`, `--impure-env`, `--dry-run`, `--check`, and trailing `...rest`
	passthrough args).

## Experimental Features and `impure-env`

- **Evaluator features** (e.g. `pipe-operators`, `parse-toml-timestamps`,
	`fetch-closure`, `verified-fetches`) in `flake.nix`'s `nixConfig` work
	automatically for files imported by `flake.nix` (syntax features used
	directly inside `flake.nix` itself still require `extra-conf` / `extra_conf`).
- **Daemon-side features** (e.g. `ca-derivations`, `impure-derivations`,
	`blake3-hashes`, `git-hashing`, `recursive-nix`) must be configured on
	`nix-daemon` explicitly via `extra-conf` / `extra_conf`.
- **`impure-env`** forwards `GITHUB_TOKEN` by default (via
	`configurable-impure-env` and `NIX_CONFIG`). Entries support `NAME` (from
	runner env), `NAME=VALUE` (non-secret literal), and `NAME:SOURCE` (alias,
	e.g. `NODE_AUTH_TOKEN:GITHUB_TOKEN`). Nix tokenizes `impure-env` on
	whitespace, so values cannot contain spaces.
