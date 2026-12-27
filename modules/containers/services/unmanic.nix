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
      cfg = config.modules.nixos.containers.services.unmanic;
      inherit (config.modules.nixos.containers) user mediaDir;

      configDir = "${cfg.dataDir}/.unmanic/config";
      # Merged over its settings.json on every start; the rest stays as set in the web UI
      settings = pkgs.writeText "unmanic-settings.json" (
        builtins.toJSON {
          ui_port = cfg.containerPort;
          enable_library_scanner = true;
          run_full_scan_on_start = false; # Its disk load locks the *arrs' databases after boot
          schedule_full_scan_minutes = 720; # The nightly backup restarts it, so a 24 h timer may never fire
          cache_path = "${cfg.dataDir}/cache"; # Not /tmp, which may be in RAM
        }
      );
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
        };
      }
      (lib.mkIf cfg.enable {
        # Yields the CPU to the others (default: 100) under EEVDF, the fallback: scx_lavd ignores cgroup
        # weights and goes by `Nice`, below. No IOWeight: NVMe's `none` scheduler ignores it
        systemd.services.${cfg.serviceName}.serviceConfig.CPUWeight = 20;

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
