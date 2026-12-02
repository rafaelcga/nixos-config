{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.modules.nixos.containers.services.firefly-iii;
  inherit (config.modules.nixos.containers) user bridge;
  configModules = config.modules.nixos;

  passwordSecret = config.sops.secrets."passwords/services".path;
  appKeyUnit = "firefly-iii-app-key";
  appKeyFile = "/run/${appKeyUnit}/app_key";
  appUrlFile = config.sops.templates."firefly-iii/app_url".path;
in
lib.mkMerge [
  {
    modules.nixos.containers.services.firefly-iii = {
      uid = 11;
      containerPort = 80;
      dataDir = "/var/lib/firefly-iii";
    };
  }
  (lib.mkIf cfg.enable {
    sops = {
      # Shared service password, from which the APP_KEY is derived
      secrets."passwords/services".restartUnits = [ "container@firefly-iii.service" ];

      templates."firefly-iii/app_url" = lib.mkIf configModules.caddy.enable {
        owner = user.name;
        restartUnits = [ "container@firefly-iii.service" ];
        content = "https://firefly.${config.sops.placeholder."web_domain"}";
      };
      secrets."web_domain" = lib.mkIf configModules.caddy.enable {
        sopsFile = configModules.sops-nix.commonSopsFile;
      };
    };

    containers.firefly-iii = {
      bindMounts = lib.mkMerge [
        { ${passwordSecret}.isReadOnly = true; }
        (lib.mkIf configModules.caddy.enable { ${appUrlFile}.isReadOnly = true; })
      ];

      config = {
        networking.firewall.allowedTCPPorts = [ cfg.containerPort ];

        # Laravel's APP_KEY must be exactly 32 bytes (AES-256), so derive it from
        # the service password: base64 of its SHA-256 digest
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
            # `_FILE` values are exported after the plain ones, so this overrides
            # the module's default APP_URL with the domain from sops
            (lib.mkIf configModules.caddy.enable { APP_URL_FILE = appUrlFile; })
          ];
        };
      };
    };

    modules.nixos.caddy = lib.mkIf configModules.caddy.enable {
      virtualHosts.firefly = {
        originHost = cfg.address;
        originPort = cfg.containerPort;
        loginPaths = [ "/login" ];
        # Firefly III sends its own nonce-based CSP; this one only has to not block it
        extraConfig = ''
          header Content-Security-Policy "default-src 'self'; script-src 'self' 'unsafe-inline' 'unsafe-eval'; style-src 'self' 'unsafe-inline'; img-src 'self' data: blob:; font-src 'self' data:; connect-src 'self'; manifest-src 'self'; object-src 'none'; frame-ancestors 'self'; form-action 'self'; base-uri 'self';"
        '';
      };
    };
  })
]
