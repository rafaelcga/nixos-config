{
  flake.modules.nixos.unmanic =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      cfg = config.modules.nixos.unmanic;

      jsonFormat = pkgs.formats.json { };

      # Written over settings.json on every start, like any key set in `settings`
      defaultSettings = {
        ui_address = "";
        ssl_enabled = false;
        log_path = "${cfg.dataDir}/.unmanic/logs";
        plugins_path = "${cfg.dataDir}/.unmanic/plugins";
        userdata_path = "${cfg.dataDir}/.unmanic/userdata";
        debugging = false;
        log_buffer_retention = 0; # Days
        first_run = false;
        library_path = "/library";
        enable_library_scanner = false;
        schedule_full_scan_minutes = 1440;
        follow_symlinks = true;
        concurrent_file_testers = 2;
        run_full_scan_on_start = false;
        clear_pending_tasks_on_restart = true;
        auto_manage_completed_tasks = false;
        compress_completed_tasks_logs = false;
        max_age_of_completed_tasks = 91; # Days
        always_keep_failed_tasks = true;
        cache_path = "/tmp/unmanic"; # Temporary files while processing
        installation_name = "";
        installation_public_address = "";
        remote_installations = [ ];
        distributed_worker_count_target = 0;
      };
    in
    {
      options.modules.nixos.unmanic = {
        enable = lib.mkEnableOption "Enable Unmanic package and service";

        package = lib.mkPackageOption pkgs.local "unmanic" { };

        dataDir = lib.mkOption {
          type = lib.types.str;
          default = "/var/lib/unmanic";
          description = ''
            The directory where Unmanic stores its configuration and state.
            This replaces the traditional /opt/unmanic path
          '';
        };

        settings = lib.mkOption {
          type = lib.types.submodule {
            freeformType = jsonFormat.type;
            # Read by this module; any other settings.json key is accepted as is
            options = {
              ui_port = lib.mkOption {
                type = lib.types.port;
                default = 8888;
                description = "The port Unmanic listens on";
              };

              config_path = lib.mkOption {
                type = lib.types.str;
                default = "${cfg.dataDir}/.unmanic/config";
                description = "Path to the configuration directory";
              };
            };
          };
          default = { };
          description = "Unmanic settings.json keys; overwrite the ones set through the WebUI";
        };

        openFirewall = lib.mkOption {
          type = lib.types.bool;
          default = false;
          description = ''
            Open ports in the firewall for the webinterface
          '';
        };

        user = lib.mkOption {
          type = lib.types.str;
          default = "unmanic";
          description = "User account under which Unmanic runs";
        };

        group = lib.mkOption {
          type = lib.types.str;
          default = "unmanic";
          description = "Group under which Unmanic runs";
        };
      };

      config = lib.mkIf cfg.enable {
        modules.nixos.unmanic.settings = lib.mapAttrs (_: lib.mkDefault) defaultSettings;

        users = {
          users = lib.mkIf (cfg.user == "unmanic") {
            unmanic = {
              isSystemUser = true;
              group = cfg.group;
              home = cfg.dataDir;
              description = "Unmanic service user";
            };
          };

          groups = lib.mkIf (cfg.group == "unmanic") {
            unmanic = { };
          };
        };

        environment.systemPackages = [ cfg.package ];

        networking.firewall = lib.mkIf cfg.openFirewall {
          allowedTCPPorts = [ cfg.settings.ui_port ];
        };

        systemd.services.unmanic = rec {
          description = "Unmanic - Library Optimiser";
          wantedBy = [ "multi-user.target" ];
          wants = [ "network-online.target" ];
          after = wants;

          environment = {
            HOME_DIR = cfg.dataDir;
          };

          serviceConfig = {
            Type = "simple";
            User = cfg.user;
            Group = cfg.group;
            SupplementaryGroups = [
              "video"
              "render"
            ];

            ExecStartPre =
              let
                nixSettingsJson = pkgs.writeText "unmanic-nix-settings.json" (builtins.toJSON cfg.settings);
                unmanicJsonPath = "${cfg.settings.config_path}/settings.json";
              in
              lib.getExe (
                pkgs.writeShellApplication {
                  name = "setup-unmanic-settings";
                  runtimeInputs = with pkgs; [
                    coreutils
                    jq
                  ];
                  text = ''
                    set -euo pipefail

                    mkdir -p "${cfg.settings.config_path}"

                    echo "Evaluating Unmanic settings"
                    if [[ ! -f "${unmanicJsonPath}" ]]; then
                        echo "No existing settings.json found. Creating a new one..."
                        cp "${nixSettingsJson}" "${unmanicJsonPath}"
                        chmod 644 "${unmanicJsonPath}"
                    else
                        echo "Existing settings.json found. Merging Nix settings..."
                        if jq -s '.[0] * .[1]' "${unmanicJsonPath}" "${nixSettingsJson}" > "${unmanicJsonPath}.tmp"; then
                            mv "${unmanicJsonPath}.tmp" "${unmanicJsonPath}"
                            chmod 644 "${unmanicJsonPath}"
                            echo "Merge successful."
                        else
                            echo "Failed to merge JSON files. The existing settings.json might be corrupted."
                            exit 1
                        fi
                    fi
                  '';
                }
              );

            ExecStart = "${lib.getExe cfg.package}";
            Restart = "always";
            RestartSec = 30;

            WorkingDirectory = cfg.dataDir;
            StateDirectory = lib.mkIf (cfg.dataDir == "/var/lib/unmanic") "unmanic";

            # Security options:
            CapabilityBoundingSet = [ "" ];
            NoNewPrivileges = true;
            SystemCallArchitectures = "native";
            RestrictAddressFamilies = [
              "AF_UNIX"
              "AF_INET"
              "AF_INET6"
            ];
            RestrictNamespaces = !config.boot.isContainer;
            RestrictRealtime = true;
            RestrictSUIDSGID = true;
            ProtectControlGroups = !config.boot.isContainer;
            ProtectClock = true;
            ProtectHostname = true;
            ProtectKernelLogs = !config.boot.isContainer;
            ProtectKernelModules = !config.boot.isContainer;
            ProtectKernelTunables = !config.boot.isContainer;
            ProtectSystem = true;
            LockPersonality = true;
            PrivateTmp = !config.boot.isContainer;
            RemoveIPC = true;
            SystemCallFilter = [
              "@system-service"
              "~@privileged"
            ];
            SystemCallErrorNumber = "EPERM";
          };
        };
      };
    };
}
