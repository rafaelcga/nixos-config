{ config, lib, ... }:
let
  cfg = config.modules.nixos.containers.services.navidrome;
  inherit (config.modules.nixos.containers) user;

  musicDir = "/media/Music";
in
lib.mkMerge [
  {
    modules.nixos.containers.services.navidrome = {
      uid = 16;
      containerPort = 4533;
      dataDir = "/var/lib/navidrome";
      excludeFromBackup = [ "cache/**" ];
      userMounts.${musicDir} = {
        hostPath = "/mnt/media/Music";
        isReadOnly = true;
      };
    };
  }
  (lib.mkIf cfg.enable {
    containers.navidrome.config = {
      services.navidrome = {
        enable = true;
        user = user.name;
        inherit (user) group;
        openFirewall = true;

        settings = {
          Address = "0.0.0.0";
          Port = cfg.containerPort;
          MusicFolder = musicDir;
          EnableInsightsCollector = false;
        };
      };
    };
  })
]
