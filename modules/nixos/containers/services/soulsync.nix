{ config, lib, ... }:
let
  cfg_containers = config.modules.nixos.containers.services;
  inherit (config.modules.nixos.containers) dataDir mediaDir;

  hostDir = "${dataDir}/soulsync";
  # One shared downloads folder: slskd's finished files, and the streaming
  # sources' downloads. slskd's own, like SoulSync's compose file does
  downloadsDir =
    if cfg_containers.slskd.enable then "${dataDir}/slskd/downloads" else "${hostDir}/downloads";
in
{
  modules.nixos.containers.services.soulsync = {
    uid = 15;
    engine = "oci";
    image = "docker.io/boulderbadgedad/soulsync:latest";
    containerPort = 8008;
    # Databases. The other app folders are mounted from inside it, so one
    # host folder holds (and backs up) everything
    dataDir = "/app/data";
    excludeFromBackup = [
      "logs/**"
      "downloads/**"
      "Staging/**"
    ];
    # Imports in progress and, without slskd (which cleans its own), downloads
    cleanDirs = [
      "downloads"
      "Staging"
    ];
    environment = {
      # Root inside is the host's container user (`ociHostId` = 0)
      PUID = "0";
      PGID = "0";
      UMASK = "002";
      TZ = config.time.timeZone;
      SOULSYNC_CONFIG_PATH = "/app/config/config.json";
    };

    userMounts = lib.mkMerge [
      # `storage`: covers, avatars and album staging, otherwise lost with the container
      (lib.genAttrs' [ "config" "logs" "Staging" "storage" ] (
        dir:
        lib.nameValuePair "/app/${dir}" {
          hostPath = "${hostDir}/${dir}";
          isReadOnly = false;
        }
      ))
      {
        # The default download path (Settings → Downloads)
        "/app/downloads" = {
          hostPath = downloadsDir;
          isReadOnly = false;
        };
        # The music library (Settings → Library → Folders → Music Library Folder)
        "/app/Transfer" = {
          hostPath = "${mediaDir}/Music";
          isReadOnly = false;
        };
      }
      # qBittorrent's downloads at the path it reports
      (lib.mkIf cfg_containers.qbittorrent.enable {
        "${cfg_containers.qbittorrent.dataDir}/downloads" = {
          hostPath = "${dataDir}/qbittorrent/downloads";
          isReadOnly = false;
        };
      })
    ];
  };
}
