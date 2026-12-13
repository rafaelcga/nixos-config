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
        containers.unmanic = {
          config = {
            imports = [ nixosModules.unmanic ];

            modules.nixos.unmanic = {
              enable = true;
              inherit (user) user group;
              package = pkgs.local.unmanic;

              inherit (cfg) dataDir;
              settings = {
                ui_port = cfg.containerPort;
                enable_library_scanner = true;
                run_full_scan_on_start = true;
                cache_path = "${cfg.dataDir}/cache"; # Not /tmp, which may be in RAM
              };
            };
          };
        };
      })
    ];
}
