{
  flake.modules.nixos.containers =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      userName = config.modules.nixos.user.name;
      cfg = config.modules.nixos.containers.services.qbittorrent;
      servarr = config.modules.nixos.containers.services.servarr;
      inherit (config.modules.nixos.containers) user;

      # Replaced at service start with the PBKDF2 hash from sops
      passwordSecret = config.sops.secrets."qbittorrent/password_hash".path;
      passwordPlaceholder = "@QBITTORRENT_PASSWORD_HASH@";
      # Replaced with the VPN's forwarded port, or dropped (a random one) until it has one
      portPlaceholder = "@QBITTORRENT_PORT@";
    in
    lib.mkMerge [
      {
        modules.nixos.containers.vpns.qbittorrent = {
          uid = 14;
          portForwarding = true;
        };

        modules.nixos.containers.services.qbittorrent = {
          uid = 6;
          containerPort = 8080;
          dataDir = "/var/lib/qBittorrent";
          vpn = "qbittorrent";
          # Applied live; read at start too (see `portPlaceholder`)
          forwardedPort.command = ''
            if systemctl is-active --quiet qbittorrent.service; then
              ${lib.getExe pkgs.curl} --fail --silent --show-error \
                --retry 10 --retry-connrefused --retry-delay 3 \
                --data-urlencode "json={\"listen_port\":$PORT}" \
                http://127.0.0.1:${toString cfg.containerPort}/api/v2/app/setPreferences
            fi
          '';
          excludeFromBackup = [
            "downloads/**"
            "qBittorrent/data/logs/**"
          ];
          secrets."qbittorrent/password_hash" = {
            owner = "container";
            mount = true;
          };
        };
      }
      (lib.mkIf cfg.enable {
        containers.qbittorrent = {
          config =
            { config, pkgs, ... }:
            let
              savePath = "${cfg.dataDir}/downloads";
              tempPath = "${savePath}/incomplete";
              recycleBin = "${savePath}/.RecycleBin";
              configFile = "${config.services.qbittorrent.profileDir}/qBittorrent/config/qBittorrent.conf";
            in
            {
              # Runs after the module has installed qBittorrent.conf from `serverConfig`
              systemd.services.qbittorrent.serviceConfig.ExecStartPre = lib.mkAfter [
                (pkgs.writeShellScript "qbittorrent-fill-config" ''
                  hash="$(< "${passwordSecret}")"
                  port_file="${cfg.forwardedPort.file}"
                  if [[ -r $port_file ]]; then
                    port_expr="s|${portPlaceholder}|$(< "$port_file")|"
                  else
                    port_expr="/${portPlaceholder}/d"
                  fi
                  ${lib.getExe pkgs.gnused} -i \
                    -e "s|${passwordPlaceholder}|$hash|" \
                    -e "$port_expr" \
                    "${configFile}"
                '')
              ];

              services.qbittorrent = {
                enable = true;
                inherit (user) user group;

                webuiPort = cfg.containerPort;
                profileDir = cfg.dataDir;

                serverConfig = {
                  LegalNotice.Accepted = true;

                  BitTorrent.Session = {
                    AlternativeGlobalDLSpeedLimit = 0;
                    AlternativeGlobalUPSpeedLimit = 0;
                    QueueingSystemEnabled = true;
                    IgnoreSlowTorrentsForQueueing = true;
                    SlowTorrentsDownloadRate = 100;
                    SlowTorrentsUploadRate = 100;
                    # Queued seeds don't count towards private trackers' seeding time
                    MaxActiveUploads = -1;
                    MaxActiveTorrents = -1;
                    AnonymousModeEnabled = true;
                    Port = portPlaceholder;
                    DefaultSavePath = savePath;
                    Preallocation = true;
                    TempPath = tempPath;
                    TempPathEnabled = true;
                  };

                  Preferences = {
                    General.Locale = "en";
                    Downloads = {
                      SavePath = savePath;
                      TempPath = tempPath;
                    };
                    WebUI = {
                      Username = userName;
                      Password_PBKDF2 = passwordPlaceholder;
                      HostHeaderValidation = false;
                      CSRFProtection = false;
                      # The forwarded port's live update (`forwardedPort.command`) and qbit-manage
                      LocalHostAuth = false;
                    }
                    # The *arr apps (servarr container) skip the login
                    // lib.optionalAttrs servarr.enable {
                      AuthSubnetWhitelistEnabled = true;
                      AuthSubnetWhitelist = "${servarr.address}/32";
                    };
                  };
                };
              };

              # Weekly cleanup, in case a torrent's files are left behind
              services.qbit-manage = {
                enable = true;
                inherit (user) user group;

                settings = {
                  qbt = {
                    host = "127.0.0.1:${toString cfg.containerPort}";
                    user = null;
                    pass = null;
                  };
                  directory = {
                    root_dir = savePath;
                    recycle_bin = recycleBin;
                    orphaned_dir = "${savePath}/orphaned_data";
                  };
                  cat = { };
                  # Tags torrents with the private flag, for `share_limits.private`
                  settings.private_tag = "private";
                  # Either must be non-empty
                  tracker.other.tag = "other";

                  # Stopped by qBittorrent at a limit, then removed on the next run
                  share_limits =
                    let
                      limits = {
                        max_seeding_time = "14d";
                        cleanup = true;
                        share_limit_action = "Stop";
                        add_group_to_tag = false;
                      };
                    in
                    {
                      # No ratio limit: trackers require seeding time whatever the ratio (Milnueve: 96 h)
                      private = limits // {
                        priority = 1;
                        include_any_tags = [ "private" ];
                      };
                      default = limits // {
                        priority = 2;
                        max_ratio = 2.0;
                      };
                    };

                  recyclebin = {
                    enabled = true;
                    empty_after_x_days = 7;
                    save_torrents = false;
                  };

                  # Files no torrent references: moved to `orphaned_dir`, deleted a week later
                  orphaned = {
                    empty_after_x_days = 7;
                    min_file_age_minutes = 24 * 60;
                    exclude_patterns = [ "${recycleBin}/**" ];
                    # Larger runs are skipped: review those by hand
                    max_orphaned_files_to_delete = 50;
                  };
                };

                commands = {
                  remOrphaned = true;
                  remUnregistered = true;
                  shareLimits = true;
                  tagUpdate = true;
                };
              };

              systemd = {
                services.qbit-manage = {
                  # Only from the timer, not at boot or on switch
                  wantedBy = lib.mkForce [ ];
                  after = [ "qbittorrent.service" ];
                  requires = [ "qbittorrent.service" ];
                };
                timers.qbit-manage = {
                  wantedBy = [ "timers.target" ];
                  timerConfig = {
                    OnCalendar = "weekly";
                    Persistent = true;
                    RandomizedDelaySec = "1h";
                  };
                };
              };
            };
        };
      })
    ];
}
