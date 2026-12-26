{
  flake.modules.nixos.caddy =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      inherit (config.modules.nixos) crowdsec;
      cfg = config.modules.nixos.caddy;
      cfgCaddy = config.services.caddy;

      # Own key, not the firewall bouncer's: a shared key shares LAPI's stream cursor
      crowdsecBouncer = crowdsec.bouncers.caddy;
      cfgCrowdsec = config.services.crowdsec;
      ownIpAllowlist = "own-public-ip";

      ddns = config.modules.nixos.containers.services.ddns-updater;
      # Its DynamicUser state, inside the container's root
      ddnsHistory = "/var/lib/nixos-containers/ddns-updater/var/lib/private/ddns-updater/updates.json";

      envServiceName = "caddy-env";
      envFile = "/var/lib/${envServiceName}/caddy.env";

      globalConfig = lib.concatStringsSep "\n" [
        ''
          admin 127.0.0.1:${toString cfg.adminPort}
          # Reloads would otherwise wait forever for open connections
          grace_period 10s

          acme_dns porkbun {
              api_key {$PORKBUN_API_KEY}
              api_secret_key {$PORKBUN_API_SECRET_KEY}
          }

          # Redirect plain HTTP on the HTTPS port to HTTPS (same host and port)
          servers :443 {
              listener_wrappers {
                  http_redirect
                  tls
              }
          }
        ''
        (lib.optionalString crowdsec.enable ''
          crowdsec {
              api_url http://127.0.0.1:${crowdsec.lapiPort}
              api_key {$CROWDSEC_API_KEY}
              appsec_url http://127.0.0.1:${crowdsec.appsecPort}
          }
        '')
      ];

      commonBlock = ''
        tls {
            resolvers 9.9.9.9 1.1.1.1
        }

        encode

        header {
            Content-Security-Policy "default-src 'self'; script-src 'self'; style-src 'self'; img-src 'self' data:; font-src 'self'; connect-src 'self'; media-src 'self'; object-src 'none'; prefetch-src 'self'; child-src 'self'; frame-src 'self'; worker-src 'self'; frame-ancestors 'none'; form-action 'self'; base-uri 'self'; upgrade-insecure-requests; block-all-mixed-content;"
            Permissions-Policy "accelerometer=(), ambient-light-sensor=(), battery=(), bluetooth=(), gyroscope=(), hid=(), interest-cohort=(), magnetometer=(), serial=(), usb=(), xr-spatial-tracking=()"
            X-Content-Type-Options nosniff
            X-Frame-Options SAMEORIGIN
            Strict-Transport-Security "max-age=31536000; includeSubDomains; preload"
            X-Robots-Tag none
            Referrer-Policy strict-origin-when-cross-origin
        }
        header -Server
      '';

      abortNonLocal = ''
        @denied not remote_ip private_ranges {$PUBLIC_IP}
        abort @denied
      '';

      # Default JSON format, as CrowdSec's `crowdsecurity/caddy-logs` parser expects;
      # group-readable for CrowdSec (see `extraGroups`)
      mkLogFormat = hostName: ''
        output file ${cfgCaddy.logDir}/access-${hostName}.log {
            mode 0640
            roll_size 100MiB
            roll_keep 5
            roll_keep_for 14d
        }
      '';

      mkRoute =
        {
          directives,
          isLocal ? false,
        }:
        ''
          ${commonBlock}
          route {
              ${lib.optionalString isLocal abortNonLocal}
              ${lib.optionalString crowdsec.enable ''
                crowdsec
                appsec
              ''}
              ${directives}
          }
        '';

      mkVirtualHost =
        name: host:
        lib.nameValuePair "${name}.{$DOMAIN}" {
          logFormat = mkLogFormat name;
          extraConfig = mkRoute {
            directives = ''
              ${host.extraConfig}
              reverse_proxy ${host.originHost}:${host.originPort}
            '';
            inherit (host) isLocal;
          };
        };

      healthEndpoint = {
        "health.{$DOMAIN}" = {
          logFormat = mkLogFormat "health";
          extraConfig = mkRoute {
            directives = "respond 200";
            isLocal = true;
          };
        };
      };

      # Builds Caddy's env (sops, public IP, CrowdSec key); reloads Caddy only on changes
      generateEnv = pkgs.writeShellApplication {
        name = "generate-caddy-env";
        runtimeInputs =
          with pkgs;
          [
            coreutils
            curl
            diffutils
            jq
            systemd
          ]
          ++ lib.optionals crowdsec.enable [
            cfgCrowdsec.package
            util-linux # runuser
          ];
        text = ''
          is_ipv4() {
            [[ $1 =~ ^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$ ]]
          }

          CURR_IP=""

          ${lib.optionalString ddns.enable ''
            # ddns-updater's record history (internal/persistence/json/models.go, v2.10.0):
            # the latest IPv4 it published, with no request of our own
            res="$(jq -r '[.records[].ips | last | .ip? // empty | select(test("^[0-9]+(\\.[0-9]+){3}$"))] | first // empty' \
              ${lib.escapeShellArg ddnsHistory} 2>/dev/null || true)"
            if is_ipv4 "$res"; then
              CURR_IP="$res"
            else
              echo "No IPv4 in ddns-updater's history, asking IP lookup services" >&2
            fi
          ''}

          # Fallback: the first service returning a valid IP
          if [[ -z $CURR_IP ]]; then
            for url in \
              "https://checkip.amazonaws.com" \
              "https://icanhazip.com" \
              "https://api.ipify.org" \
              "https://ifconfig.me/ip"; do
              res="$(curl -4 -s -f -m 3 "$url" 2>/dev/null | tr -d '[:space:]' || true)"
              if is_ipv4 "$res"; then
                CURR_IP="$res"
                break
              fi
            done
          fi

          if [[ -z "$CURR_IP" ]]; then
            echo "Error: All IP lookup providers failed or returned invalid data." >&2
            exit 1
          fi

          ${lib.optionalString crowdsec.enable ''
            CROWDSEC_API_KEY="$(cat ${crowdsecBouncer.apiKeyFile})"

            # LAN clients not resolving through AdGuard come through the router's hairpin NAT, from
            # our public IP: never ban it. As the crowdsec user, so cscli leaves no root-owned
            # database files
            cscli() {
              runuser -u ${cfgCrowdsec.user} -- cscli "$@"
            }

            sync_allowlist() {
              local items
              if ! items="$(cscli allowlists inspect ${ownIpAllowlist} --output json 2>/dev/null)"; then
                cscli allowlists create ${ownIpAllowlist} --description "Our public IP (hairpin NAT)"
                items='{}'
              fi

              local stale
              mapfile -t stale < <(jq -r --arg ip "$CURR_IP" '(.items // [])[].value | select(. != $ip)' <<<"$items")
              if ((''${#stale[@]})); then
                cscli allowlists remove ${ownIpAllowlist} "''${stale[@]}"
              fi
              # A no-op if present; else also lifts the IP's existing bans
              cscli allowlists add ${ownIpAllowlist} "$CURR_IP"
            }

            # Caddy's environment matters more: don't fail the unit over this
            sync_allowlist || echo "Warning: couldn't allowlist the public IP in CrowdSec" >&2
          ''}

          tmp="$(mktemp "${envFile}.XXXXXX")"
          trap 'rm -f "$tmp"' EXIT

          {
            cat ${config.sops.templates."caddy-env".path}
            echo "PUBLIC_IP=$CURR_IP"
            ${lib.optionalString crowdsec.enable ''echo "CROWDSEC_API_KEY=$CROWDSEC_API_KEY"''}
          } >"$tmp"

          if cmp -s "$tmp" "${envFile}"; then
            echo "Environment unchanged (public IP: $CURR_IP)"
            exit 0
          fi

          mv "$tmp" "${envFile}"
          echo "Environment updated (public IP: $CURR_IP)"

          # --no-block: Caddy is ordered after this unit, so waiting would deadlock
          if systemctl is-active --quiet caddy.service || systemctl is-failed --quiet caddy.service; then
            echo "Reloading Caddy to apply the new environment..."
            # `caddy reload` expands the variables itself, from the environment file systemd
            # reads anew; a failed Caddy is started instead
            systemctl reload-or-restart --no-block caddy.service
          fi
        '';
      };

      virtualHostOpts = {
        options = {
          originHost = lib.mkOption {
            type = lib.types.str;
            default = "localhost";
            description = "Host to which traffic is routed";
          };

          originPort = lib.mkOption {
            type = lib.types.port;
            apply = toString;
            description = "Port at the origin host to which traffic is routed";
          };

          extraConfig = lib.mkOption {
            type = lib.types.lines;
            default = "";
            description = ''
              Additional lines of configuration appended to this virtual host in the
              automatically generated `Caddyfile`
            '';
          };

          loginPaths = lib.mkOption {
            type = lib.types.listOf lib.types.str;
            default = [ ];
            example = [ "/login" ];
            description = ''
              Login endpoints (POST) of the origin. CrowdSec bans IPs that keep
              failing on them (`local/http-login-bf`), based on Caddy's access logs
            '';
          };

          isLocal = lib.mkOption {
            type = lib.types.bool;
            default = false;
            description = "Whether to serve the route only to local systems";
          };
        };
      };
    in
    {
      options.modules.nixos.caddy = {
        enable = lib.mkEnableOption "Enable Caddy web server";

        adminPort = lib.mkOption {
          type = lib.types.port;
          default = 2019;
          description = "Listening port of the admin API (bound to 127.0.0.1)";
        };

        adminProxyPort = lib.mkOption {
          type = lib.types.port;
          default = 2020;
          description = ''
            Port of the read-only proxy exposing only the upstream status
            endpoint of the admin API (used by Homepage's Caddy widget)
          '';
        };

        externalPort = lib.mkOption {
          type = lib.types.port;
          default = 443;
          example = 4433;
          description = "HTTPS port clients use to reach Caddy (e.g. a router port forward)";
        };

        externalPortSuffix = lib.mkOption {
          type = lib.types.str;
          default = lib.optionalString (cfg.externalPort != 443) ":${toString cfg.externalPort}";
          readOnly = true;
          internal = true;
          description = "`:<externalPort>` for public URLs, empty for 443";
        };

        virtualHosts = lib.mkOption {
          type = lib.types.attrsOf (lib.types.submodule virtualHostOpts);
          default = { };
          description = "Attribute set with virtual hosts to route";
        };
      };

      config = lib.mkIf cfg.enable (
        lib.mkMerge [
          {
            services.caddy = {
              enable = true;
              openFirewall = true;
              environmentFile = envFile;
              package = pkgs.local.caddy-with-plugins;

              inherit globalConfig;
              # Runtime logs go to the journal; access logs are per virtual host
              logFormat = "level INFO";
              virtualHosts = lib.mapAttrs' mkVirtualHost cfg.virtualHosts // healthEndpoint;
            };

            sops = {
              # Rerun on secret rotation (rewrites the env file, reloads Caddy if needed)
              templates."caddy-env".restartUnits = [ "${envServiceName}.service" ];
              secrets = {
                "porkbun/api_key" = { };
                "porkbun/api_secret_key" = { };
              };

              templates."caddy-env".content = ''
                DOMAIN=${config.sops.placeholder."web_domain"}
                PORKBUN_API_KEY=${config.sops.placeholder."porkbun/api_key"}
                PORKBUN_API_SECRET_KEY=${config.sops.placeholder."porkbun/api_secret_key"}
              '';
            };

            systemd = {
              services.${envServiceName} = rec {
                description = "Generate Caddy's environment file (secrets and public IP)";
                wantedBy = [ "caddy.service" ];
                before = [ "caddy.service" ];
                after = [
                  "network-online.target"
                ]
                ++ lib.optional config.sops.useSystemdActivation "sops-install-secrets.service"
                ++ lib.optional crowdsec.enable "${crowdsecBouncer.serviceName}.service";
                wants = after;
                serviceConfig = {
                  Type = "oneshot";
                  Restart = "on-failure";
                  RestartSec = "10s";
                  StateDirectory = envServiceName;
                  UMask = "0077";
                  ExecStart = lib.getExe generateEnv;
                };
              };

              # ddns-updater only writes its history when the public IP changes
              paths.${envServiceName} = lib.mkIf ddns.enable {
                description = "Refresh Caddy's environment file when the public IP changes";
                wantedBy = [ "paths.target" ];
                pathConfig.PathChanged = ddnsHistory;
              };

              # With ddns-updater, only a safety net
              timers.${envServiceName} = {
                description = "Periodically refresh Caddy's environment file";
                wantedBy = [ "timers.target" ];
                timerConfig = {
                  OnBootSec = "5min";
                  OnUnitActiveSec = if ddns.enable then "1d" else "5min";
                };
              };
            };
          }
          # Clients resolving the domain to this host skip the router's port forward
          (lib.mkIf (cfg.externalPort != 443) {
            networking.nftables.tables.caddy-external-port = {
              family = "inet";
              content = ''
                chain prerouting {
                  type nat hook prerouting priority dstnat; policy accept;
                  fib daddr type local tcp dport ${toString cfg.externalPort} redirect to :443
                }
              '';
            };
          })
          (lib.mkIf crowdsec.enable {
            modules.nixos.crowdsec.bouncers.caddy.enable = true;

            services.crowdsec = {
              hub.collections = [ "crowdsecurity/caddy" ];

              # Login brute force: failed POSTs to `loginPaths`. 401 = wrong credentials,
              # 403 = valid but not allowed (e.g. no remote access), 429 = app rate limit
              settings.scenarios =
                let
                  loginPaths = lib.unique (
                    lib.concatMap (host: map lib.toLower host.loginPaths) (lib.attrValues cfg.virtualHosts)
                  );
                  quoted = lib.concatMapStringsSep ", " (path: "'${path}'");
                in
                lib.optional (loginPaths != [ ]) {
                  type = "leaky";
                  name = "local/http-login-bf";
                  description = "Repeated failed logins on the services behind Caddy";
                  # Lower-cased, no query string (Jellyfin's routes are case-insensitive)
                  filter = lib.concatStringsSep " && " [
                    "evt.Meta.log_type == 'http_access-log'"
                    "evt.Meta.http_verb == 'POST'"
                    "evt.Meta.http_status in ['401', '403', '429']"
                    "Split(lower(evt.Meta.http_path), '?')[0] in [${quoted loginPaths}]"
                  ];
                  groupby = "evt.Meta.source_ip";
                  # Drains one failure/min: 6 quick ones (or ~8 at one per 20 s) ban;
                  # ≤1/min (≤1440 guesses a day) is tolerated. The hub's 401/403 scenarios
                  # drain every 10 s per exact path, so they only catch fast attacks
                  capacity = 5;
                  leakspeed = "1m";
                  blackhole = "5m";
                  labels = {
                    remediation = true;
                    service = "http";
                    behavior = "http:bruteforce";
                    label = "HTTP login brute force";
                    classification = [ "attack.T1110" ];
                    confidence = 3;
                    spoofable = 0;
                  };
                };

              # Allow reading Caddy's (group-readable) access logs
              extraGroups = [ cfgCaddy.group ];

              settings.acquisitions = [
                {
                  source = "file";
                  filenames = [ "${cfgCaddy.logDir}/access-*.log" ];
                  labels.type = "caddy";
                }
              ];
            };

            systemd.services.caddy.serviceConfig.TimeoutStopSec = "20s";
          })
        ]
      );
    };
}
