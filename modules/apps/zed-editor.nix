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
        agent = {
          # Unsandboxed: bwrap blocks Unix sockets, so nix can't reach its daemon. tool_permissions
          # is the only guard.
          # Regexes catch mistakes and naive injections, not a model set on bypassing them
          # (`uv run python -c`, scripts it writes), and read_file/grep aren't gated at all.
          sandbox_permissions.allow_unsandboxed = true;
          tool_permissions =
            let
              patterns = map (pattern: {
                inherit pattern;
              });
              # Matches `c` as a command: at the start, after a separator or substitution, or
              # behind wrappers (`sudo`, `env X=1`, `timeout 5`, `xargs`), in case Zed doesn't
              # split pipes and $(...) into sub-commands
              cmd = map (
                c:
                "(^|[;&|({`]\\s*)((sudo|doas|env|command|exec|nohup|nice|time|stdbuf|timeout\\s+\\S+|xargs(\\s+-\\S+)*)\\s+|[a-z_][a-z0-9_]*=\\S*\\s+)*(${c})"
              );
              # Credentials and plaintext secrets, matched anywhere in a path or command
              credentials = [
                "\\.ssh/?([\\s'\"]|$)"
                "\\.ssh/id_"
                "ssh_host_\\w+_key"
                "sops/age"
                "/run/secrets"
                "\\.gnupg"
                "\\.password-store"
                "keyrings/"
                "\\.netrc"
                "\\.config/gh/hosts"
                "\\.claude/\\.credentials"
                "(cookies|logins|key4|cert9)\\.(sqlite|json|db)"
                "(^|[\\s/'\"=])\\.env\\b"
                # After a name, so jq's `.key` passes
                "\\w\\.(pem|key|p12|pfx)\\b"
              ];
              # File tools: deny credentials and sops data, prompt on files that run code later
              fileTool = {
                # Only prompts outside the project for edit_file/write_file
                default = "confirm";
                always_deny = patterns (
                  credentials
                  ++ [
                    "(^|/)secrets/"
                    "\\.sops\\.yaml$"
                  ]
                );
                always_confirm = patterns [
                  "(^|/)\\.git/"
                  "(^|/)\\.envrc$"
                  "(^|/)\\.github/workflows/"
                ];
              };
            in
            {
              default = "allow";
              tools = {
                edit_file = fileTool;
                write_file = fileTool;
                delete_path = fileTool;
                move_path = fileTool;
                copy_path = fileTool;
                create_directory = fileTool;
                # Unsandboxed fetch reaches any host: prompt outside docs and local servers
                fetch = {
                  default = "confirm";
                  always_allow = patterns [
                    "^https?://(localhost|127\\.0\\.0\\.1)(:|/|$)"
                    # Not api.github.com: fetch doesn't truncate, and a tree listing was 11M tokens
                    "^https://(github\\.com|raw\\.githubusercontent\\.com)/"
                    "^https://([^/]+\\.)?nixos\\.(org|wiki)/"
                    "^https://(zed\\.dev|docs\\.rs|crates\\.io|pypi\\.org|docs\\.python\\.org)/"
                  ];
                };
                terminal = {
                  always_deny = patterns (
                    credentials
                    ++ cmd [
                      "sops\\b.*\\s(-d|--decrypt|decrypt|exec-env|exec-file|--extract)\\b"
                      "gh\\s+auth\\s+token"
                      "secret-tool\\s+(lookup|search)"
                      "gpg\\b.*--export-secret"
                      "(mkfs|wipefs|fdisk|sfdisk|parted|shred|blkdiscard|cryptsetup)\\b"
                      "dd\\b.*\\bof=/dev/"
                      "(rm|chmod|chown|chgrp)\\b.*\\s(/|~|\\$home|\\$\\{home\\})/?(\\s|$)"
                    ]
                  );
                  always_confirm = patterns (
                    cmd [
                      # Privilege
                      "(sudo|doas|run0|pkexec|su)\\b"
                      # Data loss
                      "rm\\b.*\\s(-[a-z]*r|--recursive)"
                      "find\\b.*\\s-delete\\b"
                      "(chmod|chown|chgrp)\\b.*\\s(-[a-z]*r|--recursive)"
                      "git\\s+(push|clean|restore|rebase|filter-branch|filter-repo)\\b"
                      "git\\s+(reset\\s+.*--hard|checkout\\s+(.*\\s)?(--|-f)(\\s|$)|stash\\s+(drop|clear)|branch\\s+.*(?-i:-D)|tag\\s+-d|reflog\\s+(expire|delete)|update-ref\\s+-d|worktree\\s+remove|gc\\s+.*--prune)"
                      "git\\s+config\\s+.*--(global|system)"
                      "sops\\b"
                      "ssh-keygen\\b"
                      # System and user state
                      "(nix-env|nix-collect-garbage)\\b"
                      # Only activation and cleanup: builds, searches and listings run freely
                      "(nixos-rebuild(-ng)?|nh|home-manager)\\b.*\\s(switch|boot|test|dry-activate|rollback|--rollback|clean|remove-generations|expire-generations|uninstall|init|edit)\\b"
                      "nix-channel\\b.*\\s--(add|remove|update|rollback)\\b"
                      "nix-store\\s+.*--(delete|gc)"
                      "nix\\s+(store\\s+(delete|gc|optimise)|profile\\s+(install|add|remove|upgrade|rollback|wipe-history)|registry\\s+(add|remove|pin)|copy)\\b"
                      "systemctl\\b.*\\s(start|stop|restart|try-restart|reload|enable|disable|mask|unmask|kill|isolate|daemon-reload|daemon-reexec|reset-failed|edit|set-property|set-default|revert|link|preset|poweroff|reboot|halt|suspend|hibernate|soft-reboot)\\b"
                      "loginctl\\s+(terminate|kill|lock|poweroff|reboot)"
                      "(reboot|poweroff|shutdown|halt)\\b"
                      "journalctl\\b.*--(vacuum|rotate|flush)"
                      "(podman|docker)\\b.*\\s(rm|rmi|stop|kill|restart|prune|reset|secret)\\b"
                      "(kill|pkill|killall)\\b"
                      "(crontab|chsh|passwd)\\b"
                      "flatpak\\b.*\\s(install|uninstall|remove|update|override|permission-(set|remove|reset)|remote-(add|delete|modify)|repair)\\b"
                      "(dconf\\s+(write|reset|load)|gsettings\\s+(set|reset))"
                      # Network: upload, remote shells, account writes
                      "(curl|wget|xh|https?|nc|ncat|netcat|socat|telnet|ssh|scp|sftp|ftp)\\b"
                      "rsync\\b.*\\S:"
                      "gh\\s+(pr\\s+(create|merge|close|reopen|comment|edit|review|ready)|issue\\s+(create|close|reopen|comment|edit|delete|transfer)|release\\s+(create|delete|delete-asset|edit|upload)|repo\\s+(create|delete|edit|fork|rename|archive|sync)|(secret|variable)\\s+(set|delete)|workflow\\s+(run|enable|disable)|run\\s+(cancel|rerun|delete)|gist\\s+(create|delete|edit|rename)|(ssh|gpg)-key\\s+(add|delete)|auth\\s+(login|logout|refresh|setup-git|switch)|label\\s+(create|delete|edit|clone)|cache\\s+delete)\\b"
                      # GET is read-only; a method or field makes it a write
                      "gh\\s+api\\b.*\\s(-x|-f|--method|--field|--raw-field|--input)"
                      # Hidden commands
                      "(ba|z|fi|da|k|c|tc)?sh\\s+-c\\b"
                      "(eval|source)\\b"
                    ]
                    # Rewriting Zed's settings would lift these rules until the next switch
                    ++ [
                      "\\.config/zed\\b"
                      "(^|[\\s/'\"=])\\.zed/"
                    ]
                  );
                };
              };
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
                supports_thinking = llama-cpp.model.supportsThinking;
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
          # FHS for dynamic libraries. Zed reads llama-server's key from LLAMACPP_API_KEY
          # (crates/language_models/src/provider/llama_cpp.rs, v1.32.0): set at launch, as
          # it changes every boot and must stay out of the store
          package =
            if llama-cpp.enable then
              pkgs.symlinkJoin {
                inherit (pkgs.zed-editor-fhs) name meta;
                paths = [ pkgs.zed-editor-fhs ];
                nativeBuildInputs = [ pkgs.makeWrapper ];
                postBuild = ''
                  wrapProgram $out/bin/zeditor \
                    --run 'if [[ -r ${llama-cpp.apiKey.file} ]]; then export LLAMACPP_API_KEY="$(<${llama-cpp.apiKey.file})"; fi'
                '';
              }
            else
              pkgs.zed-editor-fhs;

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

        home.sessionVariables = {
          SOPS_EDITOR = "zeditor --wait";
        };
      };
    };
}
