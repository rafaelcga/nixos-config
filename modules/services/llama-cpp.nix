{
  flake.modules.nixos.llama-cpp =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      cfg = config.modules.nixos.llama-cpp;
      inherit (lib) mkOption types;
    in
    {
      options.modules.nixos.llama-cpp = {
        enable = lib.mkEnableOption "Enable a local llama.cpp server (CUDA)";

        port = mkOption {
          type = types.port;
          default = 8012; # 8080 is taken by containers' defaults
          description = "Port llama-server listens on (localhost only)";
        };

        # Model-specific defaults: swap them all when a new model drops
        model = {
          repo = mkOption {
            type = types.str;
            # Directional ablation with published evals (refusals 97 → 2/100, MMLU unchanged)
            default = "bartowski/OpenUncensored_Qwen4-35B-A3B-Uncensored-GGUF";
            description = "Hugging Face GGUF repo, downloaded on first load";
          };

          quant = mkOption {
            type = types.str;
            # Fits 16 GB VRAM + RAM: n-gram table stays on disk, ~23.5 GB resident
            default = "Q4_K_M";
            description = "Quant tag in the repo (case-insensitive)";
          };

          name = mkOption {
            type = types.str;
            default = "qwen4-35b-a3b-uncensored";
            description = "Model ID exposed by the API";
          };

          displayName = mkOption {
            type = types.str;
            default = "Qwen4 35B A3B Uncensored";
            description = "Name shown in Zed's model picker";
          };

          ctxSize = mkOption {
            type = types.ints.positive;
            default = 131072;
            description = "Context size; pinned so --fit spends VRAM on experts, not context";
          };

          supportsTools = mkOption {
            type = types.bool;
            default = true;
            description = "Whether the model can call tools (needed for Zed's agent)";
          };

          supportsThinking = mkOption {
            type = types.bool;
            default = true;
            description = "Whether the model emits reasoning, which Zed then keeps across tool calls";
          };

          vision = mkOption {
            type = types.bool;
            default = false; # Keeps VRAM for experts
            description = "Load the repo's mmproj for image input";
          };

          sampling = mkOption {
            type = with types; attrsOf (either int float);
            # Qwen's thinking-mode sampling
            default = {
              temp = 1.0;
              top-p = 0.95;
              top-k = 20;
            };
            description = "Model-recommended sampling flags for llama-server";
          };
        };

        settings = mkOption {
          type = types.attrs;
          default = { };
          example = {
            spec-type = "draft-mtp";
          };
          description = "Extra llama-server flags, overriding the ones above";
        };
      };

      config = lib.mkIf cfg.enable {
        # Prebuilt CUDA packages (pkgsCuda), as cache.nixos.org has none
        nix.settings = {
          substituters = [ "https://cache.nixos-cuda.org" ];
          trusted-substituters = [ "https://cache.nixos-cuda.org" ];
          trusted-public-keys = [
            "cache.nixos-cuda.org:74DUi4Ye579gUqzH4ziL9IyiJBlDpMRn9MBN8oNan9M="
          ];
        };

        services.llama-cpp = {
          enable = true;
          package = pkgs.pkgsCuda.llama-cpp;
          # Router mode (no model on the command line): the model loads on the first request
          # naming it, not at boot, so the GPU stays free until then. Its flags pass on to it
          settings = {
            inherit (cfg) port;
            models-preset = pkgs.writeText "llama-cpp-models.ini" (
              lib.generators.toINIWithGlobalSection { } {
                globalSection.version = 1;
                sections = {
                  # Hides the cache's copy of it, else listed as a second model
                  "*".dedup-cache-models = true;
                  # The section name is the model ID; loaded at startup only with load-on-startup
                  ${cfg.model.name}.hf-repo = "${cfg.model.repo}:${cfg.model.quant}";
                };
              }
            );
            ctx-size = cfg.model.ctxSize;
            # Sleeps after 5 min idle, freeing VRAM for games (its CUDA context stays, ~250 MiB)
            sleep-idle-seconds = 300;
          }
          // lib.optionalAttrs (!cfg.model.vision) { no-mmproj = true; }
          // cfg.model.sampling
          // cfg.settings;
        };
      };
    };

  # llama-server's chat UI as a Firefox web app
  flake.modules.homeManager.llama-cpp =
    { lib, osConfig, ... }:
    let
      cfg = osConfig.modules.nixos.llama-cpp;
    in
    lib.mkIf cfg.enable {
      modules.home-manager.firefox.webApps.llama-chat = {
        name = "Llama Chat"; # The UI's manifest name
        url = "http://127.0.0.1:${toString cfg.port}/";
        # The icon its manifest names: ggml-org/llama-brand@79dd982,
        # logo/svg/app/web/pwa-512x512.svg (npm @ggml-org/llama-brand 0.1.0, as llama.cpp v1.1.1)
        icon = ../../resources/llama-cpp/pwa-512x512.svg;
      };
    };
}
