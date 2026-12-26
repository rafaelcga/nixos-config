{ config, ... }:
let
  nixosModules = config.flake.modules.nixos;
in
{
  flake.modules.nixos.containers =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      cfg = config.modules.nixos.containers.services.unmanic;
      inherit (config.modules.nixos.containers) user mediaDir;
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
        # Yields the CPU to the others (default: 100). No IOWeight: NVMe's `none` scheduler ignores it
        systemd.services.${cfg.serviceName}.serviceConfig.CPUWeight = 20;

        containers.unmanic = {
          config = {
            imports = [ nixosModules.unmanic ];

            # Inherited by its ffmpeg workers, as Cobalt's `PROCESSING_PRIORITY`
            systemd.services.unmanic.serviceConfig.Nice = 10;

            modules.nixos.unmanic = {
              enable = true;
              inherit (user) user group;
              package = pkgs.local.unmanic;

              inherit (cfg) dataDir;
              settings = {
                ui_port = cfg.containerPort;
                enable_library_scanner = true;
                run_full_scan_on_start = false; # Its disk load locks the *arrs' databases after boot
                schedule_full_scan_minutes = 720; # The nightly backup restarts it, so a 24 h timer may never fire
                cache_path = "${cfg.dataDir}/cache"; # Not /tmp, which may be in RAM
              };
            };
          };
        };
      })
    ];
}
