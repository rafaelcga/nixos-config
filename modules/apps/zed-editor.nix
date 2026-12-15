{
  flake.modules.homeManager.zed-editor =
    {
      config,
      lib,
      osConfig,
      pkgs,
      ...
    }:
    let
      cfg = config.modules.home-manager.zed-editor;
      inherit (osConfig.modules.nixos) fonts llama-cpp;

      userSettings = {
        # UI settings
        ui_font_family = fonts.sansSerif.family;
        # Labels are 0.875 of it: 14 px, as COSMIC's
        ui_font_size = 16;
        buffer_font_family = fonts.monospace.family;
        buffer_font_size = 14;
        preferred_line_length = 80;
        wrap_guides = [ 80 ];
        terminal.dock = "right";
        # AI
        agent_servers = {
          # Claude Agent (Claude Code over ACP), installed from the ACP registry
          claude-acp = {
            type = "registry";
          };
        };
        show_edit_predictions = false;
        # Local fallback for Zed's agent (modules/services/llama-cpp.nix)
        language_models = lib.optionalAttrs llama-cpp.enable {
          "llama.cpp" = {
            api_url = "http://127.0.0.1:${toString llama-cpp.port}";
            # Listed from the module options, so Zed needs no running server to show it
            auto_discover = false;
            available_models = [
              {
                inherit (llama-cpp.model) name;
                display_name = llama-cpp.model.displayName;
                max_tokens = llama-cpp.model.ctxSize;
                supports_tools = llama-cpp.model.supportsTools;
                supports_images = llama-cpp.model.vision;
              }
            ];
          };
        };
        # Languages
        languages = {
          Python = {
            language_servers = [
              "ty"
              "ruff"
              "!basedpyright"
            ];
            code_actions_on_format = {
              "source.organizeImports.ruff" = true;
              "source.fixAll.ruff" = true;
            };
            formatter = {
              language_server = {
                name = "ruff";
              };
            };
          };
          Nix = {
            language_servers = [
              "nixd"
              "!nil"
            ];
          };
          "Shell Script" = {
            formatter = {
              external = {
                command = "shfmt";
                # Google style shell formatting
                arguments = [
                  "--filename"
                  "{buffer_path}"
                  "--indent"
                  "2"
                  "--case-indent"
                  "--binary-next-line"
                ];
              };
            };
          };
          Caddyfile = {
            formatter = {
              external = {
                command = "caddy";
                arguments = [
                  "fmt"
                  "-c"
                  "-"
                ];
              };
            };
          };
        };
        # Language-servers
        lsp = {
          nixd = {
            settings = {
              diagnostic = {
                suppress = [ "sema-primop-overridden" ];
              };
            };
          };
          texlab = {
            settings = {
              texlab = {
                build = {
                  onSave = true;
                  forwardSearchAfter = true;
                };
              };
            };
          };
        };
        # Other settings
        file_types = {
          ini = [
            "container"
            "pod"
            "build"
            "volume"
            "service"
            "timer"
            "network"
          ];
        };
      };
    in
    {
      options.modules.home-manager.zed-editor = {
        enable = lib.mkEnableOption "Enable Zed Editor";
      };

      config = lib.mkIf cfg.enable {
        programs.zed-editor = {
          inherit userSettings;
          enable = true;
          package = pkgs.zed-editor-fhs; # Use FHS for dynamic libraries

          ## EXTENSIONS AND PACKAGES
          extraPackages = with pkgs; [
            ty
            ruff
            nixd
            caddy
            shfmt
            nixfmt
            shellcheck
            powershell
            fonts.monospace.package
          ];
          extensions = [
            "ini"
            "nix"
            "toml"
            "fish"
            "latex"
            "caddyfile"
            "powershell"
            "git-firefly"
          ];
        };

        home = {
          sessionVariables = {
            SOPS_EDITOR = "zeditor --wait";
          };

          # Claude Agent user instructions: Zed has no setting, but Claude Code loads this
          file.".claude/CLAUDE.md".text = ''
            # Environment

            - There is no system `python`/`python3`. Use `uv` instead:
              - scripts: `uv run script.py` (add deps with `uv run --with <pkg> ...`)
              - inline snippets: `uv run python -c '...'`
              - Python CLI tools: `uvx <tool>`
            - This is NixOS: run other missing tools with
              `nix shell nixpkgs#<pkg> -c <cmd>` or `nix run nixpkgs#<pkg>`.
          '';
        };
      };
    };
}
