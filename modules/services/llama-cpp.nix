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

      # Glimmer 1.5's vision and tool-call fixes (#35153, #35283, #35590) came after v1.2.0:
      # drop this for plain pkgsCuda.llama-cpp once nixpkgs has a later release
      llamaCpp = pkgs.pkgsCuda.llama-cpp.override {
        nodejs_latest = pkgs.nodejs; # Cached, unlike the latest; it only bundles the web UI
      };
      package = llamaCpp.overrideAttrs (old: {
        version = "1.2.0-b13721";
        src = pkgs.fetchFromGitHub {
          owner = "ggml-org";
          repo = "llama.cpp";
          tag = "b13721";
          hash = "sha256-JDRhpQpKa7B4oIYRVqwxLPeJMCuy7fuu1+h3YvEjDpA=";
        };
        npmDepsHash = "sha256-DTRhawes52okfj8z8F5fhrU7KeAOUoxyAcb1xaaRyiw=";
        # Built here, not cached: only for fractal's GPU (Blackwell), without the test suite
        cmakeFlags = old.cmakeFlags ++ [ (lib.cmakeFeature "CMAKE_CUDA_ARCHITECTURES" "120") ];
        doCheck = false;
      });

      # Q8_0: 1.8 GB less VRAM than BF16. The encoder is the same for both models
      glimmerMmproj = "https://huggingface.co/ISTA-DASLab/Muse-Glimmer-1.5-30B-GSQ-RCO-GGUF/resolve/main/mmproj-Muse-Glimmer-1.5-30B-Q8_0.gguf";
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
        models = mkOption {
          type = types.attrsOf (
            types.submodule {
              options = {
                repo = mkOption {
                  type = types.str;
                  description = "Hugging Face GGUF repo, downloaded on first load";
                };

                quant = mkOption {
                  type = types.str;
                  description = "Quant tag in the repo (case-insensitive)";
                };

                displayName = mkOption {
                  type = types.str;
                  description = "Name shown in Zed's model picker";
                };

                mmproj = mkOption {
                  type = types.nullOr types.str;
                  default = null;
                  description = "URL of the vision projector; null picks the repo's own";
                };
              };
            }
          );
          default = {
            "muse-glimmer-1.5-30b" = {
              # GSQ-RCO: 99.7% of BF16 on ISTA's 3 benchmarks. IQ3_S scores no better, and with
              # vision and 128K of context spills layers to the CPU, halving the speed
              repo = "ISTA-DASLab/Muse-Glimmer-1.5-30B-GSQ-RCO-GGUF";
              quant = "IQ3_XXS";
              displayName = "Muse Glimmer 1.5 30B";
              mmproj = glimmerMmproj;
            };
            "muse-glimmer-1.5-30b-abliterated" = {
              # The same file with 13 of 731 tensors edited: refusals 9 → 0/12 (author's test)
              repo = "Kujirachan/Muse-Glimmer-1.5-30B-GSQ-RCO-CHiPS-Abliterated-GGUF";
              quant = "IQ3_XXS";
              displayName = "Muse Glimmer 1.5 30B Abliterated";
              mmproj = glimmerMmproj;
            };
          };
          description = "Models the router offers, by API ID; defining any replaces these";
        };

        defaultModel = mkOption {
          type = types.str;
          default = "muse-glimmer-1.5-30b";
          description = "Model ID preselected by clients";
        };

        ctxSize = mkOption {
          type = types.ints.positive;
          default = 131072;
          description = "Context size; pinned, else --fit shrinks it to what VRAM is free";
        };

        supportsTools = mkOption {
          type = types.bool;
          default = true;
          description = "Whether the models can call tools (needed for Zed's agent)";
        };

        supportsThinking = mkOption {
          type = types.bool;
          default = true;
          description = "Whether the models emit reasoning, which Zed then keeps across tool calls";
        };

        vision = mkOption {
          type = types.bool;
          default = false; # Saves ~2 GB of VRAM
          description = "Load each repo's mmproj for image input";
        };

        sampling = mkOption {
          type = with types; attrsOf (either int float);
          # Meta's recommendation for Glimmer 1.5
          default = {
            temp = 1.0;
            top-p = 0.95;
            top-k = 64;
          };
          description = "Model-recommended sampling flags for llama-server";
        };

        settings = mkOption {
          type = types.attrs;
          default = { };
          example = {
            reasoning-effort = "xhigh";
          };
          description = "Extra llama-server flags, overriding the ones above";
        };
      };

      config = lib.mkIf cfg.enable {
        assertions = [
          {
            assertion = cfg.models ? ${cfg.defaultModel};
            message = "modules.nixos.llama-cpp.defaultModel must be one of modules.nixos.llama-cpp.models";
          }
        ];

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
          inherit package;
          # Router mode (no model on the command line): the model loads on the first request
          # naming it, not at boot, so the GPU stays free until then. Its flags pass on to it
          settings = {
            inherit (cfg) port;
            models-preset = pkgs.writeText "llama-cpp-models.ini" (
              lib.generators.toINIWithGlobalSection { } {
                globalSection.version = 1;
                sections = {
                  # Hides the cache's copies of them, else listed as more models
                  "*".dedup-cache-models = true;
                }
                # The section name is the model ID; loaded at startup only with load-on-startup
                // lib.mapAttrs (
                  _: m:
                  {
                    hf-repo = "${m.repo}:${m.quant}";
                  }
                  // lib.optionalAttrs (cfg.vision && m.mmproj != null) { mmproj-url = m.mmproj; }
                ) cfg.models;
              }
            );
            # Both don't fit in VRAM: loading one unloads the other
            models-max = 1;
            ctx-size = cfg.ctxSize;
            # Not the auto 4: each slot holds its own sliding-window cache in VRAM; 2 lets Zed title
            # a thread while its agent runs
            parallel = 2;
            # One pool shared by both: an explicit --parallel splits ctx-size per slot, so requests
            # past half of it got a 400 before Zed (told the full max_tokens) compacted
            kv-unified = true;
            # Glimmer's DFlash 2 draft doesn't fit beside vision and 128K of context, and crashes
            # on CUDA (llama.cpp#35476)
            spec-type = "none";
            # Not the default 1024 MiB spare, which leaves a layer or two on the CPU
            fit-target = 512;
            # Sleeps after 5 min idle, freeing VRAM for games (its CUDA context stays, ~250 MiB)
            sleep-idle-seconds = 300;
            # %d: the credentials directory, expanded by systemd
            api-key-file = "%d/api-key";
          }
          // lib.optionalAttrs (!cfg.vision) { no-mmproj = true; }
          // cfg.sampling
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
