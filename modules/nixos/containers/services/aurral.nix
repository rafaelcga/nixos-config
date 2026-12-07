{ config, lib, ... }:
let
  cfg_containers = config.modules.nixos.containers.services;
  inherit (config.modules.nixos.containers) dataDir mediaDir;

  libraryDir = "/media/Music";
in
{
  modules.nixos.containers.services.aurral = {
    uid = 15;
    engine = "oci";
    image = "ghcr.io/lklynet/aurral:latest";
    containerPort = 3001;
    dataDir = "/config";
    # yt-dlp staging
    excludeFromBackup = [ "_staging/**" ];
    environment = {
      # Rootless podman: root inside is the container user on the host
      PUID = "0";
      PGID = "0";
      # Only read at first start; then Settings > Library
      LIBRARY_FOLDER = libraryDir;
    };

    # Download clients' folders at the paths they report, like qBittorrent's for servarr
    userMounts = lib.mkMerge [
      {
        ${libraryDir} = {
          hostPath = "${mediaDir}/Music";
          isReadOnly = false;
        };
      }
      (lib.mkIf cfg_containers.qbittorrent.enable {
        "${cfg_containers.qbittorrent.dataDir}/downloads" = {
          hostPath = "${dataDir}/qbittorrent/downloads";
          isReadOnly = false;
        };
      })
      (lib.mkIf cfg_containers.slskd.enable {
        "${cfg_containers.slskd.dataDir}/downloads" = {
          hostPath = "${dataDir}/slskd/downloads";
          isReadOnly = false;
        };
      })
      (lib.mkIf cfg_containers.deemix.enable {
        "/downloads" = {
          hostPath = "${dataDir}/deemix/downloads";
          isReadOnly = false;
        };
      })
    ];
  };
}
