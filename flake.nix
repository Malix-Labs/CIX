{
  description = "CIX — Nix-first CI tooling and reusable GitHub Actions workflows";

  inputs = {
    nixpkgs.url = "https://channels.nixos.org/nixos-unstable/nixexprs.tar.zst";

    flake-parts = {
      url = "github:hercules-ci/flake-parts";
      inputs.nixpkgs-lib.follows = "nixpkgs";
    };

    systems.url = "github:nix-systems/default";

    schemas-evaluator = {
      url = "github:Malix-Labs/Nix_Schemas-Evaluator";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    nix-fast-build.url = "github:Malix-Labs/nix-fast-build/malix";

    git-hooks = {
      url = "github:cachix/git-hooks.nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  outputs =
    inputs@{ flake-parts, ... }:
    flake-parts.lib.mkFlake { inherit inputs; } {
      imports = [
        inputs.git-hooks.flakeModule
      ];

      systems = import inputs.systems;

      perSystem =
        {
          config,
          inputs',
          pkgs,
          ...
        }:
        let
          inherit (pkgs) lib;

          runtimeEnv = {
            CIX_NIXPKGS_PATH = "${inputs.nixpkgs}";
            CIX_FLAKE_SCHEMAS_PATH = "${inputs.schemas-evaluator.inputs.flake-schemas}";
            CIX_SCHEMAS_EVALUATOR_PATH = "${inputs.schemas-evaluator}";
            CIX_SELECT_NIX = "${./nix/select.nix}";
            CIX_PLAN_NIX = "${./nix/plan.nix}";
            CIX_RUN_NIX = "${./nix/run.nix}";
            CIX_NIX_CONFIG_NIX = "${./nix/nix-config.nix}";
          };

          wrapperArgs = lib.concatLists (
            lib.mapAttrsToList (k: v: [
              "--set"
              k
              v
            ]) runtimeEnv
          );

          mkCixApp =
            name: runtimeInputs:
            pkgs.writers.writeNuBin name {
              makeWrapperArgs =
                wrapperArgs
                ++ lib.optionals (runtimeInputs != [ ]) [
                  "--prefix"
                  "PATH"
                  ":"
                  (lib.makeBinPath runtimeInputs)
                ];
            } (lib.readFile (./scripts + "/${name}.nu"));

          cix-plan = mkCixApp "cix-plan" [ ];
          cix-run = mkCixApp "cix-run" [ inputs'.nix-fast-build.packages.default ];
        in
        {
          _module.args.pkgs = inputs'.nixpkgs.legacyPackages;

          pre-commit.settings.hooks = {
            nixfmt.enable = true;
            deadnix.enable = true;
            statix.enable = true;
            nufmt.enable = true;
            nu-check.enable = true;
            nu-lint.enable = true;
            actionlint.enable = true;
            markdownlint-cli2 = {
              enable = true;
              excludes = [
                "^LICENSE\\.md$"
                "^\\.github/.*"
              ];
            };
          };

          packages = {
            inherit cix-plan cix-run;
            default = cix-run;
          };

          checks.unit-tests =
            pkgs.runCommand "cix-unit-tests"
              {
                nativeBuildInputs = [
                  pkgs.nushell
                  pkgs.bash
                ];
              }
              ''
                cd ${./.}
                HOME=$TMPDIR nu tests/unit.nu
                touch $out
              '';

          devShells.default = pkgs.mkShell {
            inputsFrom = [ config.pre-commit.devShell ];
            packages = with pkgs; [
              jq
              nushell
            ];
            inherit (config.pre-commit) shellHook;
          };
        };
    };
}
