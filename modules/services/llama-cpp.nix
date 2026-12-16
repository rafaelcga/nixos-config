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

      keyUnit = "llama-cpp-api-key";
      keyDir = "/run/${keyUnit}";
      userName = config.modules.nixos.user.name;
    in
    {
      options.modules.nixos.llama-cpp = {
        enable = lib.mkEnableOption "Enable a local llama.cpp server (CUDA)";

        port = mkOption {
          type = types.port;
          default = 8012; # 8080 is taken by containers' defaults
          description = "Port llama-server listens on (localhost only)";
        };

        apiKey = {
          unit = mkOption {
            type = types.str;
            default = "${keyUnit}.service";
            readOnly = true;
            internal = true;
            description = "Unit generating the API key; clients order themselves after it";
          };

          file = mkOption {
            type = types.str;
            default = "${keyDir}/key";
            readOnly = true;
            internal = true;
            description = "The API key, readable by the host's user only (e.g. for Zed)";
          };

          envFile = mkOption {
            type = types.str;
            default = "${keyDir}/openai.env";
            readOnly = true;
            internal = true;
            description = "Root-only `OPENAI_API_KEY=<key>`, for services' `EnvironmentFile`";
          };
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
            # %d: the credentials directory, expanded by systemd
            api-key-file = "%d/api-key";
          }
          // lib.optionalAttrs (!cfg.model.vision) { no-mmproj = true; }
          // cfg.model.sampling
          // cfg.settings;
        };

        # A random key per boot, never in the store: only its user, Open WebUI and Zed can
        # call the API, not other local users or a web page reaching 127.0.0.1
        systemd.services.${keyUnit} = {
          description = "Generate the llama.cpp API key";
          before = [ "llama-cpp.service" ];
          serviceConfig = {
            Type = "oneshot";
            RemainAfterExit = true;
            RuntimeDirectory = keyUnit;
            RuntimeDirectoryMode = "0711";
            RuntimeDirectoryPreserve = true;
            UMask = "0077";
          };
          # Kept if present: a restart mustn't break the clients' copies of it
          script = ''
            key=${lib.escapeShellArg cfg.apiKey.file}
            if [[ ! -s $key ]]; then
              ${lib.getExe pkgs.openssl} rand -hex 32 >"$key"
            fi
            chown ${lib.escapeShellArg userName} "$key"
            printf 'OPENAI_API_KEY=%s\n' "$(<"$key")" >${lib.escapeShellArg cfg.apiKey.envFile}
          '';
        };

        systemd.services.llama-cpp = {
          requires = [ cfg.apiKey.unit ];
          after = [ cfg.apiKey.unit ];
          # Root reads the user's file; the DynamicUser server gets a private copy
          serviceConfig.LoadCredential = [ "api-key:${cfg.apiKey.file}" ];
        };
      };
    };

}
