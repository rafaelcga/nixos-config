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

      # For Glimmer 1.5's fixes (#35153, #35283, #35590), after v1.2.0: drop once nixpkgs has them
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
              # 99.7% of BF16 on ISTA's 3 benchmarks. IQ3_S is no better and spills layers to the CPU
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
          # Router mode: the model loads on the first request naming it, not at boot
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
            # Each slot holds its own cache in VRAM; 2 lets Zed title a thread while its agent runs
            parallel = 2;
            # An explicit --parallel splits ctx-size per slot: requests past half of it got a 400
            kv-unified = true;
            # Glimmer's DFlash 2 draft doesn't fit in VRAM, and crashes on CUDA (llama.cpp#35476)
            spec-type = "none";
            # Not the default 1024 MiB spare, which leaves a layer or two on the CPU
            fit-target = 512;
            # Sleeps after 5 min idle, freeing VRAM for games (its CUDA context stays, ~250 MiB)
            sleep-idle-seconds = 300;
            # No API key: only same-origin browser requests, else any website could call the API
            cors-origins = "localhost";
          }
          // lib.optionalAttrs (!cfg.vision) { no-mmproj = true; }
          // cfg.sampling
          // cfg.settings;
        };

        # The web UI saves its settings there; without a home, it tried /.config
        systemd.services.llama-cpp.environment.XDG_CONFIG_HOME = "/var/lib/llama-cpp";
      };
    };

  # Its built-in web UI, as a Firefox web app (modules/apps/firefox/web-apps.nix)
  flake.modules.homeManager.llama-cpp =
    {
      lib,
      osConfig,
      pkgs,
      ...
    }:
    let
      cfg = osConfig.modules.nixos.llama-cpp;
    in
    lib.mkIf cfg.enable {
      modules.home-manager.firefox.webApps.llama-cpp = {
        name = "Llama Chat";
        url = "http://127.0.0.1:${toString cfg.port}/";
        # Its own favicon, in white: the black original vanishes on dark launchers
        icon = pkgs.runCommand "llama-cpp-icon.svg" { } ''
          sed 's/#111111/#ffffff/g' ${osConfig.services.llama-cpp.package.src}/ui/lib/ui/static/favicon.svg >$out
        '';
      };
    };
}
