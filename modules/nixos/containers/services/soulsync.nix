{ config, lib, ... }:
let
  cfg_containers = config.modules.nixos.containers.services;
  cfg = cfg_containers.soulsync;
  inherit (config.modules.nixos.containers) dataDir mediaDir;

  hostDir = "${dataDir}/soulsync";
  # Navidrome's path for the library (see `userMounts`)
  musicDir = "/media/Music";
  # One shared downloads folder: slskd's finished files, and the streaming
  # sources' downloads. slskd's own, like SoulSync's compose file does
  downloadsDir =
    if cfg_containers.slskd.enable then "${dataDir}/slskd/downloads" else "${hostDir}/downloads";
in
lib.mkMerge [
  {
    modules.nixos.containers.services.soulsync = {
      uid = 15;
      engine = "oci";
      image = "docker.io/boulderbadgedad/soulsync:latest";
      containerPort = 8008;
      # Databases. The other app folders are mounted from inside it, so one
      # host folder holds (and backs up) everything
      dataDir = "/app/data";
      # Logs, and music on its way in (the library itself is not backed up)
      excludeFromBackup = [
        "logs/**"
        "downloads/**"
        "Staging/**"
      ];
      # Not `Staging`: the import inbox, whose files wait for review. slskd
      # cleans the shared downloads folder itself
      cleanDirs = lib.optional (!cfg_containers.slskd.enable) "downloads";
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
          # The music library (Settings → Library → Folders → Music Library Folder), at
          # Navidrome's path: SoulSync stores the paths Navidrome reports, and only acts
          # on files (deletes, retags) found where they say, not by guessing
          ${musicDir} = {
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
  # Downloads failing verification wait in `ss_quarantine` for review, with no
  # time limit: keep slskd's cleanup off them
  (lib.mkIf (cfg.enable && cfg_containers.slskd.enable) {
    systemd.tmpfiles.settings."20-clean-container-dirs"."${downloadsDir}/ss_quarantine".x = { };
  })
]
