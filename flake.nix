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
          runtimeEnv = {
            CIX_NIXPKGS_PATH = "${inputs.nixpkgs}";
            CIX_FLAKE_SCHEMAS_PATH = "${inputs.schemas-evaluator.inputs.flake-schemas}";
            CIX_SCHEMAS_EVALUATOR_PATH = "${inputs.schemas-evaluator}";
            CIX_SELECT_NIX = "${./nix/select.nix}";
          };

          cix-plan = pkgs.writeShellApplication {
            name = "cix-plan";
            runtimeInputs = [ pkgs.jq ];
            inherit runtimeEnv;
            text = builtins.readFile ./scripts/cix-plan.sh;
          };

          cix-run = pkgs.writeShellApplication {
            name = "cix-run";
            runtimeInputs = [ inputs'.nix-fast-build.packages.default ];
            inherit runtimeEnv;
            text = builtins.readFile ./scripts/cix-run.sh;
          };
        in
        {
          _module.args.pkgs = inputs'.nixpkgs.legacyPackages;

          pre-commit.settings.hooks = {
            nixfmt.enable = true;
            deadnix.enable = true;
            statix.enable = true;
            shellcheck.enable = true;
            shfmt.enable = true;
          };

          packages = {
            inherit cix-plan cix-run;
            default = cix-run;
          };

          devShells.default = pkgs.mkShell {
            inputsFrom = [ config.pre-commit.devShell ];
            packages = with pkgs; [
              actionlint
              jq
            ];
            shellHook = ''
              ${config.pre-commit.shellHook}
            '';
          };
        };
    };
}
