{
  flake.modules.nixos.containers =
    {
      config,
      lib,
      pkgs,
      utils,
      ...
    }:
    let
      userName = config.modules.nixos.user.name;
      cfg_containers = config.modules.nixos.containers.services;
      cfg = cfg_containers.soulsync;
      inherit (config.modules.nixos.containers) dataDir mediaDir user;

      musicDir = "/media/Music";
      # Shared with slskd: its finished files and the streaming sources' downloads
      downloadsDir = "${dataDir}/slskd/downloads";

      # Replaced by the sops secret when applied; SoulSync encrypts them at rest on start
      secret = name: { _secret = config.sops.secrets.${name}.path; };

      # Merged into SoulSync's stored settings before each start; the rest stays as set in the UI
      settings = lib.foldl lib.recursiveUpdate { } [
        {
          soulseek = {
            download_path = "/app/downloads";
            # The music library folder
            transfer_path = musicDir;
          };
          library.music_paths = [ musicDir ];
          import.staging_path = "/app/Staging";
          # Per batch, and the download pool; imports run 3 at a time regardless
          download_source.max_concurrent = 4;
          # Fingerprint every import ("Verify downloads")
          acoustid = {
            enabled = true;
            api_key = secret "acoustid/api_key";
            # The account key: lookups need it from 2027
            user_key = secret "acoustid/user_key";
          };
          watchlist = {
            global_include_albums = true;
            global_include_eps = true;
            global_include_singles = false;
          };
          # Imports verify themselves: the library rescan can be weekly
          repair.jobs.acoustid_scanner.interval_hours = acoustidScanHours;
        }
        (lib.optionalAttrs cfg_containers.navidrome.enable {
          active_media_server = "navidrome";
          navidrome = {
            base_url = cfg_containers.navidrome.url;
            username = userName;
            password = secret "passwords/services";
          };
        })
        (lib.optionalAttrs cfg_containers.slskd.enable {
          soulseek = {
            slskd_url = cfg_containers.slskd.url;
            api_key = secret "slskd/slskd";
          };
        })
        (lib.optionalAttrs cfg_containers.qbittorrent.enable {
          torrent_client = {
            name = "qBittorrent";
            inherit (cfg_containers.qbittorrent) url;
            username = userName;
            password = secret "passwords/services";
          };
        })
        (lib.optionalAttrs cfg_containers.servarr.enable {
          prowlarr = {
            url = cfg_containers.servarr.urls.prowlarr;
            api_key = secret "servarr/prowlarr";
          };
        })
        (lib.optionalAttrs cfg_containers.trawl.enable {
          flaresolverr.url = "${cfg_containers.trawl.url}/";
        })
      ];

      # Those `settings` use
      secretNames = [
        "acoustid/api_key"
        "acoustid/user_key"
      ]
      ++ lib.optional cfg_containers.slskd.enable "slskd/slskd"
      ++ lib.optional cfg_containers.servarr.enable "servarr/prowlarr"
      ++ lib.optional (
        cfg_containers.navidrome.enable || cfg_containers.qbittorrent.enable
      ) "passwords/services";

      acoustidScanHours = 168;

      # Automations SoulSync seeds, turned off by action: no account connected for them
      disabledActions = [
        "import_lastfm_listening"
        "import_listenbrainz_listening"
        # Deezer is only a metadata source, which needs no sign-in
        "check_deezer_signin"
      ];

      applySettings = pkgs.writeShellApplication {
        name = "soulsync-apply-settings";
        runtimeInputs = with pkgs; [
          jq
          sqlite
          util-linux
        ];
        text =
          let
            # In the container unit's RuntimeDirectory (set by oci-containers)
            resolved = "/run/${cfg.name}/settings.json";
            quote = value: "'${value}'";
          in
          ''
            db=${lib.escapeShellArg "${dataDir}/soulsync/music_library.db"}
            # Its files belong to the container user: root must not create the journal
            sql() { runuser -u ${user.user} -- sqlite3 -cmd '.timeout 30000' "$db" "$@"; }

            if [[ ! -f $db ]] || [[ -z $(sql "SELECT 1 FROM metadata WHERE key = 'app_config'") ]]; then
              echo "No settings stored yet: applied on the next start"
              exit 0
            fi

            umask 077
            new=$(mktemp)
            trap 'rm -f "$new" ${resolved}' EXIT
            ${utils.genJqSecretsReplacementSnippet settings resolved}
            sql "SELECT value FROM metadata WHERE key = 'app_config'" |
              jq --slurpfile managed ${resolved} '. * $managed[0]' >"$new"
            chown ${user.user} "$new"

            sql <<SQL
            UPDATE metadata SET value = CAST(readfile('$new') AS TEXT) WHERE key = 'app_config';
            -- Pauses every movie, TV and YouTube automation
            INSERT OR REPLACE INTO metadata (key, value) VALUES ('automation_master_video_enabled', '0');
            UPDATE automations SET enabled = 0
              WHERE action_type IN (${lib.concatMapStringsSep ", " quote disabledActions});
            UPDATE automations SET trigger_config = json_set(trigger_config, '$.interval', ${toString acoustidScanHours})
              WHERE action_type = 'run_repair_job'
                AND json_extract(action_config, '$.job_id') = 'acoustid_scanner';
            SQL
          '';
      };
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
          # Read by `applySettings`, on the host
          secrets = lib.genAttrs secretNames (_: { });
          environment = {
            # Root inside is the host's container user (`ociHostId` = 0)
            PUID = "0";
            PGID = "0";
            # 022, not 002: every container shares this user, so group-write adds nothing
            UMASK = "022";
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
      (lib.mkIf cfg.enable {
        # Before the container: SoulSync rewrites its settings from memory while running
        systemd.services.${cfg.serviceName}.preStart = lib.mkAfter (lib.getExe applySettings);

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
    ];
}
