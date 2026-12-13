{
  flake.modules.nixos.containers =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      cfg = config.modules.nixos.containers.services.firefly-iii;
      inherit (config.modules.nixos.containers) user bridge;
      inherit (config.modules.nixos) caddy notify;
      inherit (config.time) timeZone;

      passwordSecret = config.sops.secrets."passwords/services".path;
      importerSecret = name: config.sops.secrets.${name}.path;
      appKeyUnit = "firefly-iii-app-key";
      appKeyFile = "/run/${appKeyUnit}/app_key";
      appUrlFile = config.sops.templates."firefly-iii/app_url".path;

      importerSecrets = [
        "firefly-iii/importer_token"
        "enable_banking/app_id"
        "enable_banking/private_key"
      ];
      importerVhost = "importer";

      # Data Importer JSON configs imported daily; group-writable to drop new ones in
      autoImportDir = "${cfg.dataDir}/auto-import";
      autoImportUnit = "firefly-iii-auto-import";

      scripts = lib.fileset.toSource {
        root = ./.;
        fileset = lib.fileset.unions [
          ./auto-import.py
          ./classify.py
          ./classify-rules.toml
        ];
      };
      python = pkgs.python3.withPackages (p: [
        p.pyjwt
        p.cryptography
      ]);
      # Firefly III API access, for classify.py
      classifyEnv = {
        FIREFLY_URL = "http://localhost";
        FIREFLY_TOKEN_FILE = importerSecret "firefly-iii/importer_token";
      };
    in
    lib.mkMerge [
      {
        modules.nixos.containers.services.firefly-iii = {
          uid = 11;
          # nginx, enabled by the firefly-iii modules
          containerPort = 80;
          containerPorts.firefly-iii-importer = 8080;
          dataDir = "/var/lib/firefly-iii";
          caddy = {
            firefly = {
              loginPaths = [ "/login" ];
              # Firefly III sends its own nonce-based CSP; this one only has to not block it
              extraConfig = ''
                header Content-Security-Policy "default-src 'self'; script-src 'self' 'unsafe-inline' 'unsafe-eval'; style-src 'self' 'unsafe-inline'; img-src 'self' data: blob:; font-src 'self' data:; connect-src 'self'; manifest-src 'self'; object-src 'none'; frame-ancestors 'self'; form-action 'self'; base-uri 'self';"
              '';
            };

            # No login: LAN and home VPN only
            firefly-importer = {
              service = "firefly-iii-importer";
              isLocal = true;
              extraConfig = ''
                header Content-Security-Policy "default-src 'self'; script-src 'self' 'unsafe-inline' 'unsafe-eval'; style-src 'self' 'unsafe-inline'; img-src 'self' data: blob:; font-src 'self' data:; connect-src 'self'; manifest-src 'self'; object-src 'none'; frame-ancestors 'self'; form-action 'self' https:; base-uri 'self';"
              '';
            };
          };

          secrets = {
            # Shared service password, from which the APP_KEY is derived
            "passwords/services".mount = true;
          }
          // lib.genAttrs importerSecrets (_: {
            owner = "container";
            mount = true;
          });

          templates."firefly-iii/app_url" = lib.mkIf caddy.enable {
            owner = "container";
            content = "https://firefly.${config.sops.placeholder."web_domain"}${caddy.externalPortSuffix}";
          };
        };
      }
      (lib.mkIf cfg.enable {
        containers.firefly-iii = {
          config =
            { config, ... }:
            {
              # APP_KEY must be 32 bytes (AES-256): base64 of the password's SHA-256 digest
              systemd.services.${appKeyUnit} = rec {
                description = "Derive the Firefly III APP_KEY from the service password";
                requiredBy = [ "firefly-iii-setup.service" ];
                before = requiredBy;
                serviceConfig = {
                  Type = "oneshot";
                  RemainAfterExit = true;
                  RuntimeDirectory = appKeyUnit;
                  RuntimeDirectoryMode = "0755";
                  RuntimeDirectoryPreserve = true;
                  # Runs as root: the shared password secret is root-only
                  UMask = "0077";
                  ExecStart = lib.getExe (
                    pkgs.writeShellApplication {
                      name = appKeyUnit;
                      runtimeInputs = with pkgs; [
                        coreutils
                        openssl
                      ];
                      text = ''
                        key="$(openssl dgst -sha256 -binary <"${passwordSecret}" | base64)"
                        echo "base64:$key" >"${appKeyFile}"
                        chown ${user.name}:${user.group} "${appKeyFile}"
                      '';
                    }
                  );
                };
              };

              services.firefly-iii = {
                enable = true;
                enableNginx = true;
                inherit (user) user group;
                inherit (cfg) dataDir;

                settings = lib.mkMerge [
                  {
                    APP_ENV = "production";
                    APP_KEY_FILE = appKeyFile;
                    TZ = timeZone;
                    # Requests come from Caddy (or forwarded ports) through the bridge host
                    TRUSTED_PROXIES = bridge.ipv4.host;
                  }
                  # Overrides the default APP_URL: `_FILE` values are exported last
                  (lib.mkIf caddy.enable { APP_URL_FILE = appUrlFile; })
                ];
              };

              # Imports bank data through Enable Banking. It has no login of its own:
              # anyone reaching it can write to Firefly III with the stored token
              services.firefly-iii-data-importer = {
                enable = true;
                enableNginx = true;
                virtualHost = importerVhost;
                inherit (user) user group;
                # Inside the backed-up dataDir
                dataDir = "${cfg.dataDir}/importer";

                settings = lib.mkMerge [
                  {
                    APP_ENV = "production";
                    LOG_LEVEL = "info";
                    TZ = timeZone;
                    TRUSTED_PROXIES = bridge.ipv4.host;
                    # Firefly III's nginx, in the same container
                    FIREFLY_III_URL = "http://localhost";
                    FIREFLY_III_ACCESS_TOKEN_FILE = importerSecret "firefly-iii/importer_token";
                    ENABLE_BANKING_APP_ID_FILE = importerSecret "enable_banking/app_id";
                    ENABLE_BANKING_PRIVATE_KEY_FILE = importerSecret "enable_banking/private_key";
                    IMPORT_DIR_ALLOWLIST = autoImportDir;
                  }
                  # Links back to Firefly III use its public URL
                  (lib.mkIf caddy.enable { VANITY_URL_FILE = appUrlFile; })
                ];
              };

              services.nginx.virtualHosts.${importerVhost}.listen =
                map
                  (addr: {
                    inherit addr;
                    port = cfg.containerPorts.firefly-iii-importer;
                  })
                  [
                    "0.0.0.0"
                    "[::]"
                  ];

              # Manual runs: previews (--dry-run) and backfills (--since)
              environment.systemPackages = [
                (pkgs.writeShellScriptBin "firefly-iii-classify" ''
                  ${lib.toShellVars classifyEnv}
                  export ${lib.concatStringsSep " " (lib.attrNames classifyEnv)}
                  exec ${python.interpreter} ${scripts}/classify.py "$@"
                '')
              ];

              systemd.tmpfiles.settings."10-${autoImportUnit}".${autoImportDir}.d = {
                inherit (user) user group;
                mode = "2770";
              };

              # Imports every config in `autoImportDir`; fails on import errors and Enable Banking
              # authorizations close to expiry. Started daily by the host, which notifies
              systemd.services.${autoImportUnit} = {
                description = "Scheduled Firefly III bank imports";
                wants = [ "network-online.target" ];
                requires = [ "firefly-iii-data-importer-setup.service" ];
                after = [
                  "network-online.target"
                  "firefly-iii-data-importer-setup.service"
                  "phpfpm-firefly-iii.service"
                  "nginx.service"
                ];
                restartIfChanged = false;
                environment = classifyEnv // {
                  IMPORT_DIR = autoImportDir;
                  ARTISAN = "${config.services.firefly-iii-data-importer.package}/artisan";
                  EB_APP_ID_FILE = importerSecret "enable_banking/app_id";
                  EB_PRIVATE_KEY_FILE = importerSecret "enable_banking/private_key";
                };
                serviceConfig = {
                  Type = "oneshot";
                  User = user.name;
                  Group = user.group;
                  WorkingDirectory = config.services.firefly-iii-data-importer.package;
                  # Lets the host pick the script's output out of the systemd noise
                  SyslogIdentifier = autoImportUnit;
                  ExecStart = "${python.interpreter} ${scripts}/auto-import.py";
                };
              };
            };
        };

        environment.systemPackages = [
          (pkgs.writeShellApplication {
            name = "firefly-iii-install-config";
            runtimeInputs = with pkgs; [
              coreutils
              jq
            ];
            # Host side of the container's `autoImportDir`
            runtimeEnv.IMPORT_DIR = "${config.modules.nixos.containers.dataDir}/firefly-iii/auto-import";
            text = ''
              # Installs a Data Importer config downloaded after an Enable Banking import, e.g. to
              # renew the bank authorization. Replaces the config for the same Firefly III accounts.
              # Usage: firefly-iii-install-config CONFIG.json

              if [[ $# -ne 1 || ! -f $1 ]]; then
                echo "Usage: firefly-iii-install-config CONFIG.json" >&2
                exit 2
              fi
              if [[ $EUID -ne 0 ]]; then
                exec sudo "$0" "$(realpath "$1")"
              fi
              config="$1"

              fail() {
                echo "Error: $*" >&2
                exit 1
              }

              jq -e . "$config" >/dev/null 2>&1 || fail "$config is not valid JSON"
              [[ "$(jq -r .flow "$config")" == eb ]] \
                || fail "not an Enable Banking config (flow: $(jq -r .flow "$config"))"
              jq -e '.enable_banking_sessions | length > 0' "$config" >/dev/null \
                || fail "no Enable Banking session: run the import through the bank login first"
              # 0 is "create a new account": it would duplicate the existing one daily
              jq -e '.accounts | length > 0 and all(.[]; . > 0)' "$config" >/dev/null \
                || fail "map every bank account to an existing Firefly III account, not a new one"

              # Firefly III account IDs: identify which installed config this one replaces
              accounts="$(jq -c '[.accounts[]] | sort' "$config")"
              target=""
              for existing in "$IMPORT_DIR"/*.json; do
                [[ -e $existing ]] || continue
                if [[ "$(jq -c '[.accounts[]?] | sort' "$existing" 2>/dev/null)" == "$accounts" ]]; then
                  target="$existing"
                  break
                fi
              done
              target="''${target:-$IMPORT_DIR/account-$(jq -r 'join("-")' <<<"$accounts").json}"

              # Daily runs only need recent days: the whole history costs bank requests, which
              # PSD2 limits to ~4 a day without the user present
              tmp="$(mktemp "$IMPORT_DIR/.install.XXXXXX")"
              trap 'rm -f "$tmp"' EXIT
              jq 'if .date_range == "all" then .date_range = "partial" else . end
                | if .date_range == "partial" and (.date_range_number // 0) <= 0
                  then .date_range_number = 30 | .date_range_unit = "d" else . end' \
                "$config" >"$tmp"
              chown --reference="$IMPORT_DIR" "$tmp"
              chmod 0660 "$tmp"

              if [[ -e $target ]]; then
                cp -a "$target" "$target.prev"
                echo "Replacing $target (previous one kept as $target.prev)"
              else
                echo "Installing new config $target"
              fi
              mv "$tmp" "$target"
              trap - EXIT

              jq -r '"  bank:       \(.enable_banking_bank // "?") (\(.enable_banking_country // "?"))",
                "  accounts:   \([.accounts[]] | map(tostring) | join(", ")) (Firefly III IDs)",
                "  date range: \(if .date_range == "partial"
                  then "last \(.date_range_number) \(.date_range_unit)" else .date_range end)",
                "  rules:      \(.rules)"' "$target"
              echo "The next scheduled run uses it; avoid manual runs today (bank request limit)."
            '';
          })
        ];

        # Triggered from the host: `notify.onFailure` only covers host units, so a crash
        # inside the container, or ntfy unreachable from it, would otherwise go unnoticed
        modules.nixos.notify.onFailure = [ autoImportUnit ];

        systemd.services.${autoImportUnit} = {
          description = "Run the Firefly III bank imports in the container";
          requisite = [ cfg.unitName ];
          after = [ cfg.unitName ];
          restartIfChanged = false;
          serviceConfig.Type = "oneshot";
          script = ''
            run() { ${lib.getExe pkgs.nixos-container} run firefly-iii -- "$@"; }
            # A catch-up run right after (re)starting the container would race its boot,
            # e.g. DNS not resolving yet. Non-zero when "degraded": irrelevant here
            run systemctl is-system-running --wait >/dev/null || true
            # Retries ride out network blips lasting a few minutes; only the last one notifies
            attempts=3
            for attempt in $(seq "$attempts"); do
              run systemctl start ${autoImportUnit}.service && exit 0
              if ((attempt < attempts)); then
                echo "Attempt $attempt/$attempts failed, retrying in 5 min"
                sleep 300
              fi
            done
            # Logs live in the container's journal: surface the last attempt's in the notification
            id="$(run systemctl show --property InvocationID --value ${autoImportUnit}.service)"
            run journalctl --identifier ${autoImportUnit} "_SYSTEMD_INVOCATION_ID=$id" \
              --lines 30 --no-pager --output cat
            exit 1
          '';
        };

        # After the 02:00 backup, which stops the container, and the 04:00-06:00 upgrade window
        systemd.timers.${autoImportUnit} = lib.mkIf notify.enable {
          wantedBy = [ "timers.target" ];
          timerConfig = {
            OnCalendar = "*-*-* 07:00:00";
            RandomizedDelaySec = "30m";
            Persistent = true;
          };
        };
      })
    ];
}
