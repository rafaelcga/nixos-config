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
                      # The forwarded port's live update (`forwardedPort.command`)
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
            };
        };
      })
    ];
}
