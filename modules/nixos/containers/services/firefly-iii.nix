{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.modules.nixos.containers.services.firefly-iii;
  inherit (config.modules.nixos.containers) user bridge;
  inherit (config.modules.nixos) caddy;
  configModules = config.modules.nixos;

  passwordSecret = config.sops.secrets."passwords/services".path;
  appKeyUnit = "firefly-iii-app-key";
  appKeyFile = "/run/${appKeyUnit}/app_key";
  appUrlFile = config.sops.templates."firefly-iii/app_url".path;

  importerSecrets = [
    "firefly-iii/importer_token"
    "enable_banking/app_id"
    "enable_banking/private_key"
  ];
  importerSecret = name: config.sops.secrets.${name}.path;
  importerVhost = "importer";
in
lib.mkMerge [
  {
    modules.nixos.containers.services.firefly-iii = {
      uid = 11;
      # nginx, enabled by the firefly-iii modules
      containerPort = 80;
      containerPorts.firefly-iii-importer = 8080;
      dataDir = "/var/lib/firefly-iii";
    };
  }
  (lib.mkIf cfg.enable {
    sops = {
      secrets = lib.mkMerge [
        # Shared service password, from which the APP_KEY is derived
        { "passwords/services".restartUnits = [ "container@firefly-iii.service" ]; }
        (lib.genAttrs importerSecrets (_: {
          owner = user.name;
          restartUnits = [ "container@firefly-iii.service" ];
        }))
        (lib.mkIf caddy.enable {
          "web_domain".sopsFile = configModules.sops-nix.commonSopsFile;
        })
      ];

      templates."firefly-iii/app_url" = lib.mkIf caddy.enable {
        owner = user.name;
        restartUnits = [ "container@firefly-iii.service" ];
        content = "https://firefly.${config.sops.placeholder."web_domain"}${caddy.externalPortSuffix}";
      };
    };

    containers.firefly-iii = {
      bindMounts = lib.mkMerge [
        { ${passwordSecret}.isReadOnly = true; }
        (lib.genAttrs' importerSecrets (
          name: lib.nameValuePair (importerSecret name) { isReadOnly = true; }
        ))
        (lib.mkIf caddy.enable { ${appUrlFile}.isReadOnly = true; })
      ];

      config = {
        networking.firewall.allowedTCPPorts = lib.attrValues cfg.containerPorts;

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
          user = user.name;
          inherit (user) group;
          inherit (cfg) dataDir;

          settings = lib.mkMerge [
            {
              APP_ENV = "production";
              APP_KEY_FILE = appKeyFile;
              TZ = config.time.timeZone;
              # Requests arrive from Caddy (or forwarded ports) through the bridge host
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
          user = user.name;
          inherit (user) group;
          # Inside the backed-up dataDir
          dataDir = "${cfg.dataDir}/importer";

          settings = lib.mkMerge [
            {
              APP_ENV = "production";
              LOG_LEVEL = "info";
              TZ = config.time.timeZone;
              TRUSTED_PROXIES = bridge.ipv4.host;
              # Firefly III's nginx, in the same container
              FIREFLY_III_URL = "http://localhost";
              FIREFLY_III_ACCESS_TOKEN_FILE = importerSecret "firefly-iii/importer_token";
              ENABLE_BANKING_APP_ID_FILE = importerSecret "enable_banking/app_id";
              ENABLE_BANKING_PRIVATE_KEY_FILE = importerSecret "enable_banking/private_key";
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
      };
    };

    modules.nixos.caddy = lib.mkIf caddy.enable {
      virtualHosts = {
        firefly = {
          originHost = cfg.address;
          originPort = cfg.containerPort;
          loginPaths = [ "/login" ];
          # Firefly III sends its own nonce-based CSP; this one only has to not block it
          extraConfig = ''
            header Content-Security-Policy "default-src 'self'; script-src 'self' 'unsafe-inline' 'unsafe-eval'; style-src 'self' 'unsafe-inline'; img-src 'self' data: blob:; font-src 'self' data:; connect-src 'self'; manifest-src 'self'; object-src 'none'; frame-ancestors 'self'; form-action 'self'; base-uri 'self';"
          '';
        };

        # No login: LAN and home VPN only
        firefly-importer = {
          originHost = cfg.address;
          originPort = cfg.containerPorts.firefly-iii-importer;
          isLocal = true;
          extraConfig = ''
            header Content-Security-Policy "default-src 'self'; script-src 'self' 'unsafe-inline' 'unsafe-eval'; style-src 'self' 'unsafe-inline'; img-src 'self' data: blob:; font-src 'self' data:; connect-src 'self'; manifest-src 'self'; object-src 'none'; frame-ancestors 'self'; form-action 'self' https:; base-uri 'self';"
          '';
        };
      };
    };
  })
]
