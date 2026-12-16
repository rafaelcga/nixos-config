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

      ngramUnit = "llama-cpp-ngram";
      ngramDir = "/var/lib/${ngramUnit}";
      ngramPath = url: "${ngramDir}/${baseNameOf url}";
      ngramUrls = lib.unique (
        lib.filter (url: url != null) (lib.mapAttrsToList (_: m: m.ngram) cfg.models)
      );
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

                ngram = mkOption {
                  type = types.nullOr types.str;
                  default = null;
                  description = "URL of the n-gram table, when the repo ships it as a separate file";
                };
              };
            }
          );
          # Read from the SSD in either: neither n-gram table takes VRAM
          default = {
            qwen4-35b-a3b = {
              # GSQ-RCO: matches BF16 on ISTA's 5 benchmarks (100.2%), 14 GB on the GPU
              repo = "ISTA-DASLab/Qwen4-35B-A3B-GSQ-RCO-GGUF";
              quant = "IQ3_XXS";
              displayName = "Qwen4 35B A3B";
              # Q8_0: drifts no more than BF16 in Unsloth's tests (ISTA measured only BF16), 19 GB less
              ngram = "https://huggingface.co/ISTA-DASLab/Qwen4-35B-A3B-GSQ-RCO-GGUF/resolve/main/ngram/Qwen4-35B-A3B-ngram-Q8_0.gguf";
            };
            qwen4-35b-a3b-uncensored = {
              # Directional ablation with published evals (refusals 97 → 2/100, MMLU unchanged)
              repo = "bartowski/OpenUncensored_Qwen4-35B-A3B-Uncensored-GGUF";
              # Fits 16 GB VRAM + RAM: n-gram table stays on disk, ~23.5 GB resident
              quant = "Q4_K_M";
              displayName = "Qwen4 35B A3B Uncensored";
            };
          };
          description = "Models the router offers, by API ID; defining any replaces these";
        };

        defaultModel = mkOption {
          type = types.str;
          default = "qwen4-35b-a3b";
          description = "Model ID preselected by clients";
        };

        ctxSize = mkOption {
          type = types.ints.positive;
          default = 131072;
          description = "Context size; pinned so --fit spends VRAM on experts, not context";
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
          default = false; # Keeps VRAM for experts
          description = "Load each repo's mmproj for image input";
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
          package = pkgs.pkgsCuda.llama-cpp;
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
                  # The model's second split, which the repo keeps in another directory
                  // lib.optionalAttrs (m.ngram != null) { ple = ngramPath m.ngram; }
                ) cfg.models;
              }
            );
            # Both don't fit in VRAM: loading one unloads the other
            models-max = 1;
            ctx-size = cfg.ctxSize;
            # Not the auto 4: each slot holds its own recurrent states in VRAM (~60 MiB per
            # draft step); 2 lets Zed title a thread while its agent runs
            parallel = 2;
            # One pool shared by both: an explicit --parallel splits ctx-size per slot, so requests
            # past half of it got a 400 before Zed (told the full max_tokens) compacted
            kv-unified = true;
            # Both GGUFs carry Qwen4's MTP layer. Depth 2: ~0.68 acceptance (Unsloth), and
            # Qwen4 rolls its recurrent state back without replay up to this depth
            spec-type = "draft-mtp";
            spec-draft-n-max = 2;
            # Fewer weight uploads of the RAM-resident experts per prompt (agent prompts are long);
            # --fit sizes the bigger compute buffer
            ubatch-size = 2048;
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

        # llama-server downloads only the repo's files beside the model, not these
        systemd.services.${ngramUnit} = lib.mkIf (ngramUrls != [ ]) {
          description = "Download the llama.cpp models' n-gram tables";
          wants = [ "network-online.target" ];
          after = [ "network-online.target" ];
          path = [ pkgs.curl ];
          serviceConfig = {
            Type = "oneshot";
            RemainAfterExit = true;
            Restart = "on-failure";
            RestartSec = "5min";
            # Root, not DynamicUser: /var/lib/private would hide it from the server's DynamicUser
            StateDirectory = ngramUnit;
            StateDirectoryMode = "0755";
            UMask = "0022";
            CapabilityBoundingSet = [ "" ];
            NoNewPrivileges = true;
            PrivateDevices = true;
            PrivateTmp = true;
            ProtectHome = true;
            ProtectKernelModules = true;
            ProtectKernelTunables = true;
            ProtectSystem = "strict";
            RestrictAddressFamilies = [
              "AF_INET"
              "AF_INET6"
              "AF_UNIX" # Name lookups through nscd or resolved
            ];
          };
          # Resumes a partial download; renamed only when complete
          script = lib.concatMapStrings (url: ''
            file=${lib.escapeShellArg (ngramPath url)}
            if [[ ! -s $file ]]; then
              curl --fail --location --silent --show-error --retry 5 \
                --continue-at - --output "$file.part" ${lib.escapeShellArg url}
              mv "$file.part" "$file"
            fi
          '') ngramUrls;
        };

        systemd.services.llama-cpp = {
          # Not ordered after it: the first download (~22 GB) mustn't hold the server back
          wants = lib.optional (ngramUrls != [ ]) "${ngramUnit}.service";
          requires = [ cfg.apiKey.unit ];
          after = [ cfg.apiKey.unit ];
          # Root reads the user's file; the DynamicUser server gets a private copy
          serviceConfig.LoadCredential = [ "api-key:${cfg.apiKey.file}" ];
        };
      };
    };

}
