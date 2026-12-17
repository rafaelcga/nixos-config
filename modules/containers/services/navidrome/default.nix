{
  flake.modules.nixos.containers =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      cfg = config.modules.nixos.containers.services.navidrome;
      inherit (config.modules.nixos.containers) user mediaDir bridge;

      musicDir = "/media/Music";
      python = pkgs.python3.withPackages (p: [ p.mutagen ]);
    in
    lib.mkMerge [
      {
        modules.nixos.containers.services.navidrome = {
          uid = 16;
          containerPort = 4533;
          containerPorts.share-links = 4534;
          dataDir = "/var/lib/navidrome";
          excludeFromBackup = [ "cache/**" ];
          userMounts.${musicDir} = {
            hostPath = "${mediaDir}/Music";
            isReadOnly = true;
          };
          caddy.navidrome = {
            # Web UI only: Subsonic clients authenticate per request and failures are
            # HTTP 200, left to Navidrome's own limit below
            loginPaths = [ "/auth/login" ];
            # - Client IP headers Navidrome ranks above X-Forwarded-For: a client could
            #   pick a fresh IP per request, dodging the login limit
            # - CSP: inline app config and styles in the web UI; external artwork
            # - Share pages: song.link when share-links.py finds the platform IDs, else Navidrome's
            extraConfig = ''
              request_header -True-Client-IP
              request_header -X-Real-IP
              request_header -Remote-User
              @shareLink path_regexp ^/share/[A-Za-z0-9_-]+$
              reverse_proxy @shareLink ${cfg.urls.share-links} {
                @notFound status 404
                handle_response @notFound {
                  reverse_proxy ${cfg.url}
                }
              }
              header Content-Security-Policy "default-src 'self'; script-src 'self' 'unsafe-inline'; style-src 'self' 'unsafe-inline'; img-src 'self' data: blob: https:; media-src 'self' blob:; font-src 'self' data:; connect-src 'self'; worker-src 'self' blob:; manifest-src 'self'; object-src 'none'; frame-ancestors 'self'; form-action 'self'; base-uri 'self';"
            '';
          };
        };
      }
      (lib.mkIf cfg.enable {
        containers.navidrome.config = {
          systemd.services.navidrome-share-links = {
            description = "Navidrome share links to song.link";
            wantedBy = [ "multi-user.target" ];
            after = [ "navidrome.service" ];
            environment = {
              NAVIDROME_DB = "${cfg.dataDir}/navidrome.db";
              PORT = toString cfg.containerPorts.share-links;
            };
            serviceConfig = {
              ExecStart = "${python.interpreter} ${./share-links.py}";
              # Navidrome's user: SQLite readers of a WAL database write its -shm file
              User = user.name;
              Group = user.group;
              Restart = "on-failure";
              RestartSec = 5;

              CapabilityBoundingSet = [ "" ];
              NoNewPrivileges = true;
              ProtectSystem = "strict";
              ReadWritePaths = [ cfg.dataDir ];
              ProtectHome = true;
              PrivateTmp = true;
              PrivateDevices = true;
              ProtectClock = true;
              ProtectHostname = true;
              LockPersonality = true;
              RestrictRealtime = true;
              RestrictSUIDSGID = true;
              RestrictAddressFamilies = [
                "AF_UNIX"
                "AF_INET"
                "AF_INET6"
              ];
              SystemCallArchitectures = "native";
              SystemCallFilter = [
                "@system-service"
                "~@privileged"
              ];
            };
          };

          services.navidrome = {
            enable = true;
            inherit (user) user group;

            settings = {
              Address = "0.0.0.0";
              Port = cfg.containerPort;
              MusicFolder = musicDir;
              EnableInsightsCollector = false;

              # Failed logins per client IP and username (web UI: per IP), then refused
              # until the window ends, even with the right password
              AuthRequestLimit = 5;
              AuthWindowLength = "1h";

              # Client IPs from Caddy's X-Forwarded-For, which it sets itself: limits and
              # logs would otherwise key on Caddy, letting one attacker lock out everyone
              ExtAuth = {
                TrustedSources = "${bridge.ipv4.host}/32";
                # Trusted sources may otherwise log in as anyone with a `Remote-User`
                # header, i.e. anything on the host
                UserHeader = "";
              };
            };
          };
        };
      })
    ];
}
