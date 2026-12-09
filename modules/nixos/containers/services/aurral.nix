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
      # Root inside is the host's container user (`ociHostId` = 0)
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
      # Tidarr's `/shared/nzb_downloads`, reported to Aurral as `/downloads`
      (lib.mkIf cfg_containers.tidarr.enable {
        "/downloads" = {
          hostPath = "${dataDir}/tidarr/nzb_downloads";
          isReadOnly = false;
        };
      })
    ];
  };
}
