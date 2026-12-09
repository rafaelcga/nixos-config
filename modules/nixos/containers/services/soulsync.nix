{ config, lib, ... }:
let
  cfg_containers = config.modules.nixos.containers.services;
  inherit (config.modules.nixos.containers) dataDir mediaDir;

  hostDir = "${dataDir}/soulsync";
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
    # Streaming sources' downloads and imports in progress, once filed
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
      (lib.genAttrs' [ "config" "logs" "downloads" "Staging" "storage" ] (
        dir:
        lib.nameValuePair "/app/${dir}" {
          hostPath = "${hostDir}/${dir}";
          isReadOnly = false;
        }
      ))
      {
        # The music library (Settings → Library → Folders → Music Library Folder)
        "/app/Transfer" = {
          hostPath = "${mediaDir}/Music";
          isReadOnly = false;
        };
      }
      # Download clients' folders at the paths they report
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
    ];
  };
}
