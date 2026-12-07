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

    treefmt-nix = {
      url = "github:numtide/treefmt-nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    git-hooks = {
      url = "github:cachix/git-hooks.nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  outputs =
    inputs@{ flake-parts, ... }:
    flake-parts.lib.mkFlake { inherit inputs; } {
      imports = [
        inputs.treefmt-nix.flakeModule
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
          nixpkgsPath = "${inputs.nixpkgs}";
          flakeSchemasPath = "${inputs.schemas-evaluator.inputs.flake-schemas}";
          schemasEvaluatorPath = "${inputs.schemas-evaluator}";
          nixFastBuild = inputs'.nix-fast-build.packages.default;

          cix-plan = pkgs.writeShellApplication {
            name = "cix-plan";
            runtimeInputs = [ pkgs.jq ];
            text = ''
              PATHS_JSON="null"
              SYSTEMS_CSV=""
              TARGET="."

              while [ "$#" -gt 0 ]; do
                case "$1" in
                  --paths)
                    PATHS_JSON="$2"
                    shift 2
                    ;;
                  --systems)
                    SYSTEMS_CSV="$2"
                    shift 2
                    ;;
                  --)
                    shift
                    if [ "$#" -gt 0 ]; then
                      TARGET="$1"
                      shift
                    fi
                    ;;
                  *)
                    TARGET="$1"
                    shift
                    ;;
                esac
              done

              if [ -d "$TARGET" ]; then
                FLAKE_REF="path:$(realpath "$TARGET")"
              else
                FLAKE_REF="$TARGET"
              fi

              export CIX_FLAKE_REF="$FLAKE_REF"
              export CIX_PATHS_JSON="$PATHS_JSON"

              RAW_SYSTEMS=$(nix eval --impure --json --expr '
                let
                  nixpkgs = builtins.getFlake "path:${nixpkgsPath}";
                  inherit (nixpkgs) lib;
                  flake-schemas = builtins.getFlake "path:${flakeSchemasPath}";
                  evalLib = import "${schemasEvaluatorPath}/lib" {
                    inherit nixpkgs flake-schemas;
                  };
                  target = builtins.getFlake (builtins.getEnv "CIX_FLAKE_REF");
                  pathsEnv = builtins.getEnv "CIX_PATHS_JSON";
                  rawPaths = if pathsEnv == "" || pathsEnv == "null" then null else builtins.fromJSON pathsEnv;
                  paths = if rawPaths == null then null else map (p: if lib.isString p then lib.splitString "." p else p) rawPaths;
                  drvs = evalLib.select {
                    safe = false;
                    system = null;
                    inherit paths;
                  } target.outputs;
                  sysOf = drv: drv.system or drv.stdenv.hostPlatform.system or null;
                  systems = lib.filter (s: s != null) (map sysOf (lib.attrValues drvs));
                in
                lib.unique systems
              ')

              if [ -n "$SYSTEMS_CSV" ]; then
                jq -cn --argjson detected "$RAW_SYSTEMS" --arg csv "$SYSTEMS_CSV" '
                  ($csv | split(",") | map(gsub("^\\s+|\\s+$"; "")) | map(select(length > 0))) as $allowed
                  | $detected | map(select(. as $s | $allowed | index($s))) | sort
                '
              else
                printf '%s\n' "$RAW_SYSTEMS" | jq -c 'sort'
              fi
            '';
          };

          cix-run = pkgs.writeShellApplication {
            name = "cix-run";
            runtimeInputs = [ nixFastBuild ];
            text = ''
              SYSTEM=""
              PATHS_JSON="null"
              DRY_RUN="false"
              TARGET="."

              while [ "$#" -gt 0 ]; do
                case "$1" in
                  --system)
                    SYSTEM="$2"
                    shift 2
                    ;;
                  --paths)
                    PATHS_JSON="$2"
                    shift 2
                    ;;
                  --dry-run)
                    DRY_RUN="true"
                    shift
                    ;;
                  --)
                    shift
                    if [ "$#" -gt 0 ]; then
                      TARGET="$1"
                      shift
                    fi
                    ;;
                  *)
                    TARGET="$1"
                    shift
                    ;;
                esac
              done

              if [ -z "$SYSTEM" ]; then
                SYSTEM=$(nix config show system)
              fi

              export CIX_SYSTEM="$SYSTEM"
              export CIX_PATHS_JSON="$PATHS_JSON"

              SELECT_EXPR='flake:
                let
                  nixpkgs = builtins.getFlake "path:${nixpkgsPath}";
                  inherit (nixpkgs) lib;
                  flake-schemas = builtins.getFlake "path:${flakeSchemasPath}";
                  evalLib = import "${schemasEvaluatorPath}/lib" {
                    inherit nixpkgs flake-schemas;
                  };
                  pathsEnv = builtins.getEnv "CIX_PATHS_JSON";
                  rawPaths = if pathsEnv == "" || pathsEnv == "null" then null else builtins.fromJSON pathsEnv;
                  paths = if rawPaths == null then null else map (p: if lib.isString p then lib.splitString "." p else p) rawPaths;
                in
                evalLib.select {
                  safe = false;
                  system = builtins.getEnv "CIX_SYSTEM";
                  inherit paths;
                } flake.outputs'

              EXTRA_ARGS=()
              if [ "$DRY_RUN" = "true" ]; then
                EXTRA_ARGS+=(--dry-run)
              fi

              nix-fast-build \
                --flake "$TARGET" \
                --select "$SELECT_EXPR" \
                --impure \
                --skip-cached \
                --no-nom \
                --debug \
                --eval-workers 2 \
                --option show-trace true \
                --option accept-flake-config true \
                "''${EXTRA_ARGS[@]}"
            '';
          };
        in
        {
          _module.args.pkgs = inputs'.nixpkgs.legacyPackages;

          treefmt.programs = {
            nixfmt.enable = true;
            deadnix.enable = true;
            statix.enable = true;
            shellcheck.enable = true;
            shfmt.enable = true;
          };

          pre-commit.settings.hooks.treefmt.enable = true;

          packages = {
            inherit cix-plan cix-run;
            nix-fast-build = nixFastBuild;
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
