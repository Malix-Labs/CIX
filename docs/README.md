# CIX

Nix-first CI tooling, composite GitHub Actions, and reusable GitHub Workflows.

## Reusable Workflows

### `build.yml`

Plans target Nix systems using `cix-plan` and builds all selected flake outputs on matching GitHub runners (`cix-run`).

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

| Input | Default | Description |
| --- | --- | --- |
| `working-directory` | `"."` | Path to directory containing `flake.nix`. |
| `systems` | `""` | Comma-separated Nix systems filter (empty = auto-detect). |
| `paths` | `""` | JSON array of schema paths to select (empty = all). |
| `runner-overrides` | `""` | JSON object mapping Nix system to GitHub runner label(s), merged over defaults. |
| `extra-conf` | `""` | Additional `nix.conf` lines passed to `DeterminateSystems/nix-installer-action`. |
| `impure-env` | `"GITHUB_TOKEN"` | Whitespace-separated `NAME`, `NAME=VALUE`, or `NAME:SOURCE` entries for `impure-env`. |

#### Secrets (`build.yml`)

| Secret | Description |
| --- | --- |
| `token` | Auth token exposed as `GITHUB_TOKEN` (used for Nix `access-tokens`, Hestia, and `impure-env`). |
| `env` | Multiline `KEY=VALUE` secret string; each value is masked, exported, and forwarded via `impure-env`. |

### `check.yml`

Runs `DeterminateSystems/flake-checker-action`, `nix flake check --accept-flake-config`, and a `nix-fast-build --dry-run` across planned systems.

Accepts the same inputs and secrets as `build.yml`, plus:

| Input | Default | Description |
| --- | --- | --- |
| `nixpkgs-keys` | `""` | Nixpkgs inputs for `flake-checker-action` to validate. |

### `hestia-gc.yml`

Garbage-collects the `Mic92/hestia` GitHub Actions cache on schedule, `workflow_run` completion of `Build`, `workflow_dispatch`, or `workflow_call` (callers must grant `actions: write`).

## Composite Actions

| Action | Path | Purpose |
| --- | --- | --- |
| `nix-setup` | `.github/actions/nix-setup` | Optional `Nix-Reclaim`, `nix-installer-action@v22`, upstream key discovery, and `Mic92/hestia@v3`. |
| `cix-plan` | `.github/actions/cix-plan` | Detects systems with `cix-plan` and builds the GitHub Actions `matrix` JSON output. |
| `nix-build` | `.github/actions/nix-build` | Runs `cix-run` (or `--dry-run`) for a target system and schema paths. |
| `nix-check` | `.github/actions/nix-check` | Runs `cix-run --check` (`nix flake check --accept-flake-config`). |
| `load-secret-env` | `.github/actions/load-secret-env` | Masks, exports to `GITHUB_ENV`, and outputs keys from a `KEY=VALUE` string. |

## CLI Apps

Exposed via `packages.<system>`:

- `cix-plan`: outputs a sorted JSON array of detected Nix systems (`--paths`, `--systems`).
- `cix-run`: runs `nix-fast-build` via `schemas-evaluator` (`--system`, `--paths`, `--impure-env`, `--dry-run`, `--check`).

## Experimental Features & `impure-env`

- **Client/evaluator experimental features** (e.g. `pipe-operators`, `parse-toml-timestamps`, `fetch-closure`, `verified-fetches`) declared in `flake.nix`'s `nixConfig` work automatically.
- **Daemon-side experimental features** (e.g. `ca-derivations`, `impure-derivations`, `blake3-hashes`, `git-hashing`, `recursive-nix`) must be configured on `nix-daemon` explicitly via `extra-conf` / `extra_conf`.
- **`impure-env`** forwards `GITHUB_TOKEN` by default (via `configurable-impure-env` + `NIX_CONFIG`). Entries support `NAME` (from runner env), `NAME=VALUE` (non-secret literal), and `NAME:SOURCE` (alias, e.g. `NODE_AUTH_TOKEN:GITHUB_TOKEN`). Nix's `impure-env` splits on whitespace, so values cannot contain spaces.
