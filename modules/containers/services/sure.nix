# https://github.com/we-promise/sure: the official image as web app and job worker (syncs, imports),
# and an nspawn container with their PostgreSQL and Redis
{
  flake.modules.nixos.containers =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      cfg_containers = config.modules.nixos.containers;
      inherit (cfg_containers) dataDir user;
      inherit (cfg_containers.services) sure sure-worker sure-db;
      inherit (config.modules.nixos) caddy;
      inherit (config.modules.nixos.networking) staticIp;

      image = "ghcr.io/we-promise/sure:stable";
      storageDir = "/rails/storage";
      # Only through sockets, authenticated by user: no other container can connect. Not `/run/sure`:
      # it's the container unit's RuntimeDirectory, deleted when it stops
      socketDir = "/run/sure-sockets";
      # Sessions, and the bank credentials in the database: in `dataDir`, so it's backed up with it
      keyFile = "${dataDir}/sure-key.env";
      hostsTemplate = "sure/hosts.env";

      # What both run: the image's `rails` user is the host's container user
      app = {
        engine = "oci";
        inherit image;
        ociHostId = 1000;
        memoryLimit = 2;
        environment = {
          SELF_HOSTED = "true";
          DB_HOST = socketDir;
          POSTGRES_DB = "sure";
          POSTGRES_USER = "sure";
          REDIS_URL = "unix://${socketDir}/redis.sock";
          # HTTPS is Caddy's, which says so in X-Forwarded-Proto; the host port is plain HTTP
          RAILS_FORCE_SSL = "false";
          RAILS_ASSUME_SSL = "false";
          # After the nightly backup and the 04:00-06:00 upgrade window
          AUTO_SYNC_TIME = "06:30";
          AUTO_SYNC_TIMEZONE = config.time.timeZone;
          # No API key needed, unlike the default
          EXCHANGE_RATE_PROVIDER = "yahoo_finance";
          SECURITIES_PROVIDER = "yahoo_finance";
          # Survey loaded from PostHog
          POSTHOG_FEEDBACK_ENABLED = "false";
        };
        environmentFiles = [ keyFile ];
        # As PID 1, Ruby exits 1 on SIGTERM: every stop would alert
        extraOptions = [ "--init" ];
      };
    in
    lib.mkMerge [
      {
        modules.nixos.containers.services = {
          sure = lib.mkMerge [
            app
            {
              uid = 11;
              containerPort = 3000;
              dataDir = storageDir;
              # Against DNS rebinding: Caddy's domain, the host port and Homepage's monitor
              templates.${hostsTemplate}.content = "ALLOWED_HOSTS=${
                lib.concatStringsSep "," (
                  lib.optional caddy.enable "sure.${config.sops.placeholder."web_domain"}"
                  ++ lib.optional (staticIp != null) staticIp
                  ++ [ sure.address ]
                )
              }";
              environmentFiles = [ config.sops.templates.${hostsTemplate}.path ];
              # LAN and home VPN only: whoever signs up first is its admin
              caddy.sure = {
                isLocal = true;
                # Sure sends its own nonce-based CSP; this one only has to not block it
                extraConfig = ''
                  header Content-Security-Policy "default-src 'self'; script-src 'self' 'unsafe-inline'; style-src 'self' 'unsafe-inline'; img-src 'self' data: blob: https:; font-src 'self' data: https:; connect-src 'self'; manifest-src 'self'; worker-src 'self' blob:; object-src 'none'; frame-ancestors 'self'; form-action 'self' https:; base-uri 'self';"
                '';
              };
            }
          ];

          sure-worker = lib.mkMerge [
            app
            {
              uid = 22;
              userMounts.${storageDir} = {
                hostPath = "${dataDir}/sure";
                isReadOnly = false;
              };
              # Running jobs get 25 s to finish or go back to the queue
              extraOptions = [ "--stop-timeout=30" ];
            }
          ];

          sure-db = {
            uid = 23;
            dataDir = "/var/lib/postgresql";
          };
        };
      }
      (lib.mkIf sure.enable {
        assertions = [
          {
            assertion = sure-worker.enable && sure-db.enable;
            message = "Sure needs its worker and database: enable `containers.services.sure-worker` and `sure-db`";
          }
        ];

        systemd.tmpfiles.settings."10-sure".${socketDir}.d = {
          inherit (user) group;
          user = user.name;
          mode = "0770";
        };

        virtualisation.oci-containers.containers = {
          sure.volumes = [ "${socketDir}:${socketDir}" ];
          sure-worker = {
            volumes = [ "${socketDir}:${socketDir}" ];
            cmd = [
              "bundle"
              "exec"
              "sidekiq"
            ];
          };
        };

        systemd.services = {
          ${sure.serviceName} = {
            requires = [ sure-db.unitName ];
            after = [ sure-db.unitName ];
            # The backup only restarts what it stopped, and the worker stops along
            wants = [ sure-worker.unitName ];
            preStart = lib.mkAfter ''
              if [[ ! -s ${keyFile} ]]; then
                (umask 077 && echo "SECRET_KEY_BASE=$(${lib.getExe pkgs.openssl} rand -hex 64)" >${keyFile}.tmp)
                mv ${keyFile}.tmp ${keyFile}
              fi
            '';
          };

          # Restarts with the web app, which migrates the database for both
          ${sure-worker.serviceName} = {
            requires = [ sure.unitName ];
            partOf = [ sure.unitName ];
            after = [ sure.unitName ];
            preStart = lib.mkAfter ''
              for _ in $(seq 60); do
                ${lib.getExe pkgs.curl} --silent --fail --max-time 5 -o /dev/null ${sure.url}/up && exit 0
                sleep 5
              done
              echo "Sure isn't up after 5 minutes" >&2
              exit 1
            '';
          };
        };

        containers.sure-db = {
          bindMounts.${socketDir} = {
            hostPath = socketDir;
            isReadOnly = false;
          };

          config = {
            services.postgresql = {
              enable = true;
              # Pinned: a new major version can't read the old one's data
              package = pkgs.postgresql_18;
              ensureDatabases = [ "sure" ];
              ensureUsers = [
                {
                  name = "sure";
                  ensureDBOwnership = true;
                }
              ];
              settings = {
                listen_addresses = lib.mkForce "";
                unix_socket_directories = "/run/postgresql,${socketDir}";
              };
              identMap = "sure ${user.name} sure";
              authentication = "local sure sure peer map=sure";
            };

            # Job queue and cache: kept across restarts, not backed up
            services.redis.servers.sure = {
              enable = true;
              user = user.name;
              inherit (user) group;
              port = 0;
              unixSocket = "${socketDir}/redis.sock";
              unixSocketPerm = 600;
            };

            users.users.postgres.extraGroups = [ user.group ];
            systemd.services = lib.genAttrs [ "postgresql" "redis-sure" ] (_: {
              serviceConfig.ReadWritePaths = [ socketDir ];
            });
          };
        };
      })
    ];
}
