{
  description = "CIX — Nix-first CI tooling and reusable GitHub Actions workflows";

  inputs = {
    nixpkgs.url = "https://channels.nixos.org/nixos-unstable/nixexprs.tar.zst";

    flake-parts = {
      url = "github:hercules-ci/flake-parts";
      inputs.nixpkgs-lib.follows = "nixpkgs";
    };

    template-nix = {
      url = "github:Malix-Labs/Template-Nix";
      inputs = {
        nixpkgs.follows = "nixpkgs";
        flake-parts.follows = "flake-parts";
      };
    };

    schemas-evaluator = {
      url = "github:Malix-Labs/Nix_Schemas-Evaluator";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    nix-fast-build.url = "github:Malix-Labs/nix-fast-build/malix";
  };

  nixConfig = {
    extra-experimental-features = [
      "nix-command"
      "flakes"
      "pipe-operators"
    ];
    lint-url-literals = "warn";
    log-lines = 50;
  };

  outputs =
    inputs@{ flake-parts, template-nix, ... }:
    flake-parts.lib.mkFlake { inherit inputs; } {
      imports = [
        template-nix.flakeModules.default
        template-nix.flakeModules.nushell
      ];

      perSystem =
        {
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
            pkgs.runCommand name
              {
                nativeBuildInputs = [ pkgs.makeWrapper ];
              }
              ''
                mkdir -p $out/bin
                makeWrapper ${lib.getExe pkgs.nushell} $out/bin/${name} \
                  --add-flags "${./scripts}/${name}.nu" \
                  ${lib.escapeShellArgs (
                    wrapperArgs
                    ++ lib.optionals (runtimeInputs != [ ]) [
                      "--prefix"
                      "PATH"
                      ":"
                      (lib.makeBinPath runtimeInputs)
                    ]
                  )}
              '';

          cix-plan = mkCixApp "cix-plan" [ ];
          cix-run = mkCixApp "cix-run" [ inputs'.nix-fast-build.packages.default ];
          release = pkgs.writers.writeNuBin "release" {
            makeWrapperArgs = [
              "--prefix"
              "PATH"
              ":"
              (lib.makeBinPath (
                with pkgs;
                [
                  cocogitto
                  git-cliff
                  gh
                  git
                ]
              ))
            ];
          } (lib.readFile ./scripts/release.nu);
        in
        {
          _module.args.pkgs = inputs'.nixpkgs.legacyPackages;

          templateNix = {
            devShell.packages = with pkgs; [
              jq
            ];
            release.enable = true;
          };

          packages = {
            inherit cix-plan cix-run release;
            default = cix-run;
          };

          checks.unit-tests =
            pkgs.runCommand "cix-unit-tests"
              {
                nativeBuildInputs = with pkgs; [
                  nushell
                  bash
                ];
              }
              ''
                cd ${./.}
                HOME=$TMPDIR nu tests/unit.nu
                touch $out
              '';
        };
    };
}
