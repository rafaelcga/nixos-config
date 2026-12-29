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
      inherit (config.modules.nixos) caddy;

      musicDir = "/media/Music";
      # Shared with slskd, which also gets the streaming sources' downloads
      downloadsDir = "${dataDir}/slskd/downloads";
      acoustidScanHours = 168;

      # A sops secret in `settings`, read when applied; SoulSync encrypts it at rest
      secret = name: { _sopsSecret = name; };
      isSecret = v: v ? _sopsSecret;

      # Spotify and Tidal need HTTPS redirects off localhost: through Caddy, whose domain is a secret
      oauthCallbacks = {
        spotify = "/callback";
        tidal = "/tidal/callback";
      };
      redirectTemplate = provider: "soulsync/${provider}_redirect_uri";

      # Merged into SoulSync's stored settings on each start; the rest stays as set in the UI
      settings = lib.foldl lib.recursiveUpdate { } [
        {
          soulseek = {
            download_path = "/app/downloads";
            transfer_path = musicDir;
            # slskd's 35 searches per 220 s, spread evenly instead of in a burst
            search_min_delay_seconds = 6.5;
          };
          library.music_paths = [ musicDir ];
          import.staging_path = "/app/Staging";
          # Imports run 3 at a time regardless
          download_source.max_concurrent = 4;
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
          # The 1.05 s default drew 503s; some remain, as every SoulSync install shares its User-Agent
          musicbrainz.request_interval = 2;
          # Against bursts only: the day-long bans came from daily quotas (`patches.py`)
          spotify.min_api_interval = 1;
          # Half LRCLib's limit for identified clients: lyrics only follow imports
          lrclib = {
            request_min_gap_seconds = 1.5;
            max_requests_per_minute = 40;
          };
          # Searches reach the indexers Sonarr and Radarr also use
          prowlarr = {
            search_min_gap_seconds = 5;
            max_searches_per_minute = 10;
          };
          repair.jobs = {
            # Imports are verified already
            acoustid_scanner.interval_hours = acoustidScanHours;
            # The same song on two releases isn't a duplicate
            native_duplicate_detector.settings.ignore_cross_album = true;
          };
        }
        (lib.optionalAttrs caddy.enable (
          lib.mapAttrs (provider: _: {
            client_id = secret "${provider}/client_id";
            client_secret = secret "${provider}/client_secret";
            redirect_uri._secret = config.sops.templates.${redirectTemplate provider}.path;
          }) oauthCallbacks
          // {
            metadata = {
              # The account's own API app, not the scraped one
              fallback_source = "spotify";
              spotify_free = false;
              library_discography_source = "primary";
            };
            repair.jobs.library_retag.settings.source = "spotify";
          }
        ))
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

      secretNames = lib.unique (map (v: v._sopsSecret) (lib.collect isSecret settings));
      resolvedSettings = lib.mapAttrsRecursiveCond (v: !isSecret v) (
        _: v: if isSecret v then { _secret = config.sops.secrets.${v._sopsSecret}.path; } else v
      ) settings;

      # Every one SoulSync seeds, by action. The start log names new ones, which keep the UI's choice
      musicAutomations = {
        process_wishlist = true;
        scan_watchlist = true;
        metasync_refresh_charts = true;
        refresh_beatport_cache = true;
        # Scan after downloads, then database update, then playlist sync
        scan_library = true;
        start_database_update = true;
        start_database_update_hourly = true;
        sync_downloaded_playlists = true;
        deep_scan_library = true;
        clean_search_history = true;
        clean_completed_downloads = true;
        seeding_sweep = true;
        backup_database = true;
        full_cleanup = true;
        # Superseded by `full_cleanup`
        library_cleanup = false;
        refresh_mirrored = false;
        refresh_smart_playlists = false;
        player_notify_library = false;
        # No Last.fm or ListenBrainz account connected
        import_lastfm_listening = false;
        import_listenbrainz_listening = false;
        # Deezer is only a metadata source, with no sign-in
        check_deezer_signin = false;
        scan_watchlist_podcasts = false;
        audiobook_process_wishlist = false;
        audiobook_scan_watchlist = false;
        audiobook_purge_recycle = false;
        audiobook_scan_library = false;
      };

      # By job id; each only queues findings for review while its `dry_run` is on
      repairJobs = {
        acoustid_scanner = true;
        album_catalogue_backfill = true;
        album_completeness = true;
        album_edition_review = true;
        album_release_year_repair = true;
        album_tag_consistency = true;
        artist_merge_review = true;
        audio_corruption_detector = true;
        bpm_backfill = true;
        cache_evictor = true;
        comma_artist_splitter = true;
        compilation_origins = true;
        dead_file_cleaner = true;
        empty_folder_cleaner = true;
        expired_download_cleaner = true;
        fake_lossless_detector = true;
        genre_cleanup = true;
        genre_enrichment = true;
        library_reorganize = true;
        library_retag = true;
        mbid_mismatch_detector = true;
        metadata_gap_filler = true;
        misfiled_song_repair = true;
        missing_cover_art = true;
        missing_lyrics = true;
        monitored_discography_refresh = true;
        monitoring_list_reconcile = true;
        native_duplicate_detector = true;
        native_enrichment_sweep = true;
        orphan_file_detector = true;
        path_drift_reconcile = true;
        provider_id_check = true;
        quality_info_backfill = true;
        quality_profile_audit = true;
        replaygain_filler = true;
        short_preview_track = true;
        skip_audit_cleanup = true;
        streamed_aac_repair = true;
        suspect_album_tag_detector = true;
        track_number_repair = true;
        untagged_downloads = true;
        use_file_tags = true;
        artist_nfo_backfill = false;
        live_commentary_cleaner = false;
        unknown_artist_fixer = false;
      };

      # Not seeded by SoulSync: created as user automations, one per action
      extraAutomations = {
        # Wishlists the missing tracks of a few owned albums per run (at most 10)
        complete_incomplete_albums = {
          name = "Complete Incomplete Albums";
          trigger = {
            type = "schedule";
            config = {
              interval = 24;
              unit = "hours";
            };
          };
          config.max_albums = 3;
        };
      };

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
            sqlList = names: lib.concatMapStringsSep ", " (name: "'${name}'") names;
            namesWhere = value: set: sqlList (lib.attrNames (lib.filterAttrs (_: v: v == value) set));
            # Video automations are paused as a whole instead
            musicRows = "is_system = 1 AND owned_by IS NULL";
            repairRows = "is_system = 1 AND action_type = 'run_repair_job'";
            jobId = "json_extract(action_config, '$.job_id')";
            upsertAutomation =
              action:
              {
                name,
                trigger,
                config,
              }:
              let
                triggerConfig = builtins.toJSON trigger.config;
                actionConfig = builtins.toJSON config;
              in
              ''
                UPDATE automations SET name = '${name}', enabled = 1, trigger_type = '${trigger.type}',
                    trigger_config = '${triggerConfig}', action_config = '${actionConfig}',
                    updated_at = CURRENT_TIMESTAMP
                  WHERE is_system = 0 AND action_type = '${action}';
                INSERT INTO automations (name, trigger_type, trigger_config, action_type, action_config)
                  SELECT '${name}', '${trigger.type}', '${triggerConfig}', '${action}', '${actionConfig}'
                  WHERE NOT EXISTS (SELECT 1 FROM automations WHERE is_system = 0 AND action_type = '${action}');
              '';
          in
          ''
            db=${lib.escapeShellArg "${dataDir}/soulsync/music_library.db"}
            # As the container user, who owns the database and must own its journal
            sql() { runuser -u ${user.user} -- sqlite3 -cmd '.timeout 30000' "$db" "$@"; }

            if [[ ! -f $db ]] || [[ -z $(sql "SELECT 1 FROM metadata WHERE key = 'app_config'") ]]; then
              echo "No settings stored yet: applied on the next start"
              exit 0
            fi

            umask 077
            new=$(mktemp)
            trap 'rm -f "$new" ${resolved}' EXIT
            ${utils.genJqSecretsReplacementSnippet resolvedSettings resolved}
            sql "SELECT value FROM metadata WHERE key = 'app_config'" |
              jq --slurpfile managed ${resolved} '. * $managed[0]' >"$new"
            chown ${user.user} "$new"

            # The rows schedule; SoulSync syncs its toggles to them on start
            sql <<SQL
            UPDATE metadata SET value = CAST(readfile('$new') AS TEXT) WHERE key = 'app_config';
            INSERT OR REPLACE INTO metadata (key, value) VALUES ('automation_master_music_enabled', '1');
            -- Pauses every movie, TV and YouTube automation
            INSERT OR REPLACE INTO metadata (key, value) VALUES ('automation_master_video_enabled', '0');
            UPDATE automations SET enabled = 1
              WHERE ${musicRows} AND action_type IN (${namesWhere true musicAutomations});
            UPDATE automations SET enabled = 0
              WHERE ${musicRows} AND action_type IN (${namesWhere false musicAutomations});
            UPDATE automations SET enabled = 1
              WHERE ${repairRows} AND ${jobId} IN (${namesWhere true repairJobs});
            UPDATE automations SET enabled = 0
              WHERE ${repairRows} AND ${jobId} IN (${namesWhere false repairJobs});
            UPDATE automations SET trigger_config = json_set(trigger_config, '$.interval', ${toString acoustidScanHours})
              WHERE action_type = 'run_repair_job'
                AND ${jobId} = 'acoustid_scanner';
            ${lib.concatStrings (lib.mapAttrsToList upsertAutomation extraAutomations)}
            SQL

            undeclared=$(sql "SELECT group_concat(name, '; ') FROM automations
              WHERE (${musicRows} AND action_type NOT IN (${sqlList (lib.attrNames musicAutomations)}))
                OR (${repairRows} AND ${jobId} NOT IN (${sqlList (lib.attrNames repairJobs)}))")
            if [[ -n $undeclared ]]; then
              echo "Automations not declared, left as set in the UI: $undeclared"
            fi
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
          memoryLimit = 4;
          # Its other folders are mounted inside it, so all of it is backed up
          dataDir = "/app/data";
          excludeFromBackup = [
            "logs/**"
            "Staging/**"
            "music_library.db.backup_*" # Its own copies: restic snapshots the database, stopped
          ];
          # Read on the host by `applySettings`
          secrets = lib.genAttrs secretNames (_: { });
          templates = lib.mkIf caddy.enable (
            lib.mapAttrs' (
              provider: path:
              lib.nameValuePair (redirectTemplate provider) {
                content = "https://soulsync.${
                  config.sops.placeholder."web_domain"
                }${caddy.externalPortSuffix}${path}";
              }
            ) oauthCallbacks
          );
          # The OAuth logins run from a LAN browser
          caddy.soulsync = {
            isLocal = true;
            # Inline code, jsDelivr scripts, CDN artwork and previews, YouTube embeds; connect-src
            # https: for its service worker (webui/static/sw.js), which re-fetches artwork
            extraConfig = ''
              header Content-Security-Policy "default-src 'self'; script-src 'self' 'unsafe-inline' https://cdn.jsdelivr.net; style-src 'self' 'unsafe-inline'; img-src 'self' data: blob: https:; media-src 'self' blob: https:; font-src 'self' data:; connect-src 'self' wss: https:; frame-src 'self' https://www.youtube.com https://www.youtube-nocookie.com; worker-src 'self' blob:; manifest-src 'self'; object-src 'none'; frame-ancestors 'self'; form-action 'self'; base-uri 'self';"
            '';
          };
          environment = {
            # Root inside is the host's container user
            PUID = "0";
            PGID = "0";
            # Every container shares this user: group-write adds nothing
            UMASK = "022";
            TZ = config.time.timeZone;
            # Its default is outside the mounted folders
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
              # Navidrome's path: SoulSync only deletes or retags files at the paths Navidrome reports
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
        virtualisation.oci-containers.containers.${cfg.name} = {
          volumes = [ "${./patches.py}:/app/wsgi_patched.py:ro" ];
          # The image's command, with that entrypoint
          cmd = [
            "gunicorn"
            "-c"
            "gunicorn.conf.py"
            "wsgi_patched:application"
          ];
        };

        # Before the container starts: SoulSync overwrites them from memory while running
        systemd.services.${cfg.serviceName}.preStart = lib.mkAfter (lib.getExe applySettings);

        systemd.tmpfiles.settings = {
          # Downloads that fail verification wait there for review
          "20-clean-container-dirs"."${downloadsDir}/ss_quarantine".x = { };
          # SoulSync reports an empty folder as an unreachable share
          "30-soulsync-staging"."${dataDir}/soulsync/Staging/.keep".f = {
            inherit (user) user group;
            mode = "0664";
          };
        };
      })
    ];
}
