{ config, lib, ... }:
let
  cfg_containers = config.modules.nixos.containers.services;
  inherit (config.modules.nixos.containers) dataDir mediaDir user;

  musicDir = "/media/Music";
  # Shared with slskd: its finished files and the streaming sources' downloads
  downloadsDir = "${dataDir}/slskd/downloads";
in
lib.mkMerge [
  {
    modules.nixos.containers.services.soulsync = {
      uid = 15;
      engine = "oci";
      image = "docker.io/boulderbadgedad/soulsync:latest";
      containerPort = 8008;
      # Databases; the other app folders live inside it too, so it's all backed up
      dataDir = "/app/data";
      excludeFromBackup = [
        "logs/**"
        "Staging/**"
      ];
      environment = {
        # Root inside is the host's container user (`ociHostId` = 0)
        PUID = "0";
        PGID = "0";
        UMASK = "002";
        TZ = config.time.timeZone;
        # Its fallback is outside the app folder
        SOULSYNC_CONFIG_PATH = "/app/config/config.json";
      };

      userMounts = lib.mkMerge [
        # `storage`: covers and avatars; `Staging`: the import inbox
        (lib.genAttrs' [ "config" "logs" "Staging" "storage" ] (
          dir:
          lib.nameValuePair "/app/${dir}" {
            hostPath = "${dataDir}/soulsync/${dir}";
            isReadOnly = false;
          }
        ))
        {
          "/app/downloads" = {
            hostPath = downloadsDir;
            isReadOnly = false;
          };
          # Navidrome's path: SoulSync keeps the paths it reports, and only deletes or
          # retags files found exactly there
          ${musicDir} = {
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
      ];
    };
  }
  (lib.mkIf cfg_containers.soulsync.enable {
    systemd.tmpfiles.settings = {
      # Downloads failing verification wait there for review: keep slskd's cleanup off them
      "20-clean-container-dirs"."${downloadsDir}/ss_quarantine".x = { };
      # An empty folder reads as an unmounted share ("not reachable")
      "30-soulsync-staging"."${dataDir}/soulsync/Staging/.keep".f = {
        inherit (user) user group;
        mode = "0664";
      };
    };
  })
]
