{
  flake.modules.nixos.containers =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      localLib = config.lib.local;
      userName = config.modules.nixos.user.name;
      cfg_containers = config.modules.nixos.containers.services;
      cfg = cfg_containers.unmanic;
      inherit (cfg_containers) servarr;
      inherit (config.modules.nixos.containers) user mediaDir;

      uiPort = 8889;
      configDir = "${cfg.dataDir}/.unmanic/config";
      # Merged over its settings.json on every start; the rest stays as set in the web UI
      settings = pkgs.writeText "unmanic-settings.json" (
        builtins.toJSON {
          # Behind the login below: it has none, and its API gives out the plugins' API keys
          ui_address = "127.0.0.1";
          ui_port = uiPort;
          enable_library_scanner = true;
          run_full_scan_on_start = false; # Its disk load locks the *arrs' databases after boot
          schedule_full_scan_minutes = 720; # The nightly backup restarts it, so a 24 h timer may never fire
          cache_path = "${cfg.dataDir}/cache"; # Not /tmp, which may be in RAM
        }
      );

      arrs = [
        "radarr"
        "sonarr"
      ];
      arrSettings = config.sops.templates."unmanic/reorder-audio.json".path;
    in
    lib.mkMerge [
      {
        modules.nixos.containers.services.unmanic = {
          uid = 8;
          containerPort = 8888;
          memoryLimit = 6;
          dataDir = "/var/lib/unmanic";
          gpuPassthrough = lib.mkDefault true;
          userMounts."/media" = {
            hostPath = mediaDir;
            isReadOnly = false;
          };
          excludeFromBackup = [
            "cache/**"
            ".unmanic/logs/**"
          ];

          secrets = {
            # Bcrypt of the shared service password
            "passwords/services_bcrypt" = { };
          }
          // lib.optionalAttrs servarr.enable (lib.genAttrs (map (name: "servarr/${name}") arrs) (_: { }));
          templates = {
            # Single quotes keep systemd from expanding the `$`s
            "unmanic/env".content = "PASSWORD_HASH='${config.sops.placeholder."passwords/services_bcrypt"}'\n";
          }
          # For "Re-order audio streams by language", which asks them for the original language
          // lib.optionalAttrs servarr.enable {
            "unmanic/reorder-audio.json" = {
              owner = "container";
              content = builtins.toJSON (
                lib.mergeAttrsList (
                  map (name: {
                    "use_${name}" = true;
                    "${name}_url" = "http://${servarr.address}:${toString servarr.containerPorts.${name}}";
                    "${name}_api_key" = config.sops.placeholder."servarr/${name}";
                  }) arrs
                )
              );
            };
          };
        };
      }
      (lib.mkIf cfg.enable {
        # Yields the CPU to the others (default: 100) under EEVDF, the fallback: scx_lavd ignores cgroup
        # weights and goes by `Nice`, below. No IOWeight: NVMe's `none` scheduler ignores it
        systemd.services.${cfg.serviceName}.serviceConfig.CPUWeight = 20;

        containers.unmanic.config.services.caddy = {
          enable = true;
          # Plain HTTP on the LAN, as before
          globalConfig = "auto_https off";
          environmentFile = config.sops.templates."unmanic/env".path;
          virtualHosts.":${toString cfg.containerPort}".extraConfig = ''
            basic_auth {
              ${userName} {$PASSWORD_HASH}
            }
            reverse_proxy 127.0.0.1:${toString uiPort} {
              header_up -Authorization
            }
          '';
        };

        containers.unmanic.config.systemd.services.unmanic = {
          description = "Unmanic - Library Optimiser";
          wantedBy = [ "multi-user.target" ];
          wants = [ "network-online.target" ];
          after = [ "network-online.target" ];
          environment.HOME_DIR = cfg.dataDir;

          preStart = ''
            file=${configDir}/settings.json
            mkdir -p ${configDir}
            [[ -s $file ]] || echo '{}' >"$file"
            ${lib.getExe pkgs.jq} -s '.[0] * .[1]' "$file" ${settings} >"$file.tmp"
            mv "$file.tmp" "$file"

            ${lib.optionalString servarr.enable ''
              # Of every library: each may have its own copy
              audio=${cfg.dataDir}/.unmanic/userdata/reorder_audio_streams_by_language
              mkdir -p "$audio"
              [[ -s $audio/settings.json ]] || echo '{}' >"$audio/settings.json"
              for file in "$audio"/settings.json "$audio"/settings.*.json; do
                [[ -s $file ]] || continue
                ${lib.getExe pkgs.jq} -s '.[0] * .[1]' "$file" ${arrSettings} >"$file.tmp"
                mv "$file.tmp" "$file"
              done
            ''}

            # Installed from the web UI. 1.0.7 finds every file with subtitles in English and others out
            # of order, so each scan rewrote them all; once really reordered, it set the wrong default
            # (github.com/Unmanic/plugin.reorder_subtitle_streams_by_language, dbeff57).
            # On reviews: drop once a release's `streams_to_be_reordered` skips the `-disposition` items
            # and `order_stream_mapping` numbers them by output position
            plugin=${cfg.dataDir}/.unmanic/plugins/reorder_subtitle_streams_by_language/plugin.py
            fix=(${lib.getExe pkgs.gnupatch} --force --silent --fuzz=0 --reject-file=- "$plugin" ${./reorder-subtitles.patch})
            if [[ -f $plugin ]] && ! "''${fix[@]}" --reverse --dry-run >/dev/null; then
              if "''${fix[@]}" --forward --dry-run >/dev/null; then
                "''${fix[@]}" --forward
              else
                echo "The subtitle plugin changed: check whether it still needs its patch" >&2
              fi
            fi
          '';

          serviceConfig = localLib.hardening // {
            ExecStart = lib.getExe pkgs.local.unmanic;
            User = user.name;
            Group = user.group;
            WorkingDirectory = cfg.dataDir;
            Restart = "always";
            RestartSec = 30;
            # Inherited by its ffmpeg workers, as Cobalt's `PROCESSING_PRIORITY`
            Nice = 10;

            ProtectSystem = true; # Writes to the library and its data
            RemoveIPC = true;
            SystemCallErrorNumber = "EPERM";
          };
        };
      })
    ];
}
