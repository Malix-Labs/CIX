# Changelog

## [0.10.1] - 2026-12-30

### Bug Fixes

- **release:** push branch and tag atomically to prevent orphan tags (<https://github.com/Malix-Labs/CIX/commit/73499b8f1914d41ce29e94c561bf7364df1daae2>)

## [0.10.0] - 2026-12-30

### Features

- **release:** emit workflow outputs and add .envrc.local (<https://github.com/Malix-Labs/CIX/commit/156b26988820917598f644493410c75518f09622>)
- **release:** emit released and tag workflow outputs (<https://github.com/Malix-Labs/CIX/commit/da79ff96d57320caa14b6f01ff7d223630539f7e>)

## [0.9.2] - 2026-12-29

### Bug Fixes

- **ci:** fall back to dependency failure reason when leaf logs are absent (<https://github.com/Malix-Labs/CIX/commit/10982822c550936f156dafd6322eb02a039ee500>)

## [0.9.1] - 2026-12-29

### Bug Fixes

- **ci:** handle nix-fast-build prefixed logs, per-block diagnostics, and skip duplicate summary (<https://github.com/Malix-Labs/CIX/commit/19fcb6342cf4ab977cc136abb84de5b80ac85a32>)

## [0.9.0] - 2026-12-29

### Bug Fixes

- **ci:** resolve directory flake refs and tighten Nix error/chain parsing (<https://github.com/Malix-Labs/CIX/commit/f1ae3cb2c7807b037201b3928625b3ef2af1358b>)
- **ci:** make failure annotations and summaries Nix-agnostic and deduplicated (<https://github.com/Malix-Labs/CIX/commit/9e59ccc741b153cf2b09e16c59b81fa500772098>)

### Features

- **ci:** add summarize input to nix-setup and disable on non-build jobs (<https://github.com/Malix-Labs/CIX/commit/ae246ea26f2f4983f5a49a29af191eb2e364951f>)

## [0.8.1] - 2026-12-26

### Bug Fixes

- **ci:** collapse failure log tail and separate chained errors (<https://github.com/Malix-Labs/CIX/commit/c592a6c87e3e970140c5ec2bad01a184f541bc92>)

## [0.8.0] - 2026-12-23

### Features

- **ci:** support optional GitHub App environment in release workflow (<https://github.com/Malix-Labs/CIX/commit/7868428f119fec69b4ca36caf37638b0173281f6>)

## [0.7.0] - 2026-12-23

### Features

- **ci:** accept optional token in release and keep full system in asset names (<https://github.com/Malix-Labs/CIX/commit/6b19cfd4c13566d2f42c9fd45e4bf196a88a03e6>)

## [0.6.0] - 2026-12-23

### Features

- **ci:** add opt-in enable-userns input for build and release-assets (<https://github.com/Malix-Labs/CIX/commit/111134ec81b4d3da42487f3cc0458308fe91dd8d>)

## [0.5.1] - 2026-12-23

### Bug Fixes

- **ci:** avoid release asset filename collisions (<https://github.com/Malix-Labs/CIX/commit/ed4890bd6d082bffa2e134b6745f2077d2e5b990>)

## [0.5.0] - 2026-12-23

### Features

- **ci:** add reusable release-assets workflow (<https://github.com/Malix-Labs/CIX/commit/f401768ffe97a56b872830c8e6ebf4d8bdebe367>)

## [0.4.0] - 2026-12-22

### Features

- **ci:** emit error annotations and job summaries on build/check failures (<https://github.com/Malix-Labs/CIX/commit/8d10e3cf0a465fdd5073def7d9895dc4ab162dd9>)

## [0.3.1] - 2026-12-22

### Bug Fixes

- **release:** invoke github:Malix-Labs/CIX#release for external callers (<https://github.com/Malix-Labs/CIX/commit/0122b1d80dc4049b120f15a2a19f1880f0ab82d3>)

## [0.3.0] - 2026-12-22

### Features

- **release:** gate on templateNix.release.enable and use cog-config SSoT (<https://github.com/Malix-Labs/CIX/commit/9ce5c4755dc6894db22b116d04577fabebb6a4ca>)

## [0.2.2] - 2026-12-20

### Bug Fixes

- **release:** skip publishing when cog bump creates no new tag (<https://github.com/Malix-Labs/CIX/commit/dff832f5bce7cd39a87e22d19a00483cffcbef32>)

## [0.2.1] - 2026-12-20

### Bug Fixes

- **release:** push tag explicitly instead of --follow-tags (<https://github.com/Malix-Labs/CIX/commit/d101b47f87ccdf55025951fa9ad7961fd9675419>)

## [0.2.0] - 2026-12-20

### Features

- **release:** package scripts/release.nu as packages.release (<https://github.com/Malix-Labs/CIX/commit/14c0a8af3849d0b0bf54b4268e3228185468405e>)

## [0.1.0] - 2026-12-20

### Bug Fixes

- **ci:** remove caller concurrency block auto-merged into reusable workflows (<https://github.com/Malix-Labs/CIX/commit/2edd72ca3e4fe7961947d02772aa22033e0c30ad>)
- **merge:** preserve CIX reusable workflows (<https://github.com/Malix-Labs/CIX/commit/97464ad7de33b9b9917d8104b6ed8febffe98643>)
- **ci:** only run hestia-gc on push workflow_run events (<https://github.com/Malix-Labs/CIX/commit/b8b275da5245cf95e860786ef8e8cf3052d382bf>)
- **scripts:** harden impure-env handling and deduplicate planned systems (<https://github.com/Malix-Labs/CIX/commit/54ca8d0b879c9df83cb2882377f23f7250667bce>)
- **load-secret-env:** strip trailing CR and skip empty values (<https://github.com/Malix-Labs/CIX/commit/8b7e71b7c9f8fd7e836ad5f594972bf838f61b8c>)
- **nix-setup:** respect working_directory and bump schemas-evaluator (<https://github.com/Malix-Labs/CIX/commit/952d10766729b190e2c780cb287eeb5d0b029a84>)
- **plan:** forward target flake nixConfig experimental-features to nix eval (<https://github.com/Malix-Labs/CIX/commit/88c93cff9174b0ff892e78ac72a36a0955635077>)
- **plan:** use lazy inventory and accept-flake-config in cix-plan (<https://github.com/Malix-Labs/CIX/commit/854fdbfc6ac39fa49af583c903aa60e1d52650a1>)

### Features

- **ci:** add extra_args to nix-check and log skipped systems in cix-plan (<https://github.com/Malix-Labs/CIX/commit/18c189b424d19621875ef762a03d1493df85889a>)
- **ci:** add hestia toggle, extra_args passthrough, and matrix outputs (<https://github.com/Malix-Labs/CIX/commit/1d6bf9697753ce9c98daab5d8f3c3b833abbac03>)
- add CIX tooling (cix-plan, cix-run) and reusable CI workflows (<https://github.com/Malix-Labs/CIX/commit/de86cfb29c7f6240a33cb8ac27ae36848230e873>)

### Update

- **nix:** bump schemas-evaluator (<https://github.com/Malix-Labs/CIX/commit/926de54cc89e8bf3c94c61bcf7963ff3c0bd96aa>)
- **nix:** bump schemas-evaluator (<https://github.com/Malix-Labs/CIX/commit/c4ad80303f113bdafee9237f7dc2912a6247012f>)
- **nix:** bump schemas-evaluator (<https://github.com/Malix-Labs/CIX/commit/534bee6c3d9dfa7ab28738d635ad673ecc96aae1>)
