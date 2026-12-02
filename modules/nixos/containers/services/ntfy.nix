{
  config,
  lib,
  userName,
  ...
}:
let
  cfg = config.modules.nixos.containers.services.ntfy;
  inherit (config.modules.nixos.containers) user bridge;
  inherit (config.modules.nixos) caddy;
  inherit (config.sops) placeholder;

  envFile = config.sops.templates."ntfy/env".path;
in
lib.mkMerge [
  {
    modules.nixos.containers.services.ntfy = {
      uid = 12;
      containerPort = 2586;
      dataDir = "/var/lib/ntfy-sh";
      # Notifications must keep working during the nightly backup and upgrade
      stopDuringBackup = false;
    };
  }
  (lib.mkIf cfg.enable {
    sops = {
      secrets = lib.mkMerge [
        {
          # Publishing token (`tk_` + 29 chars), readable by publishing containers
          "ntfy/token" = {
            owner = user.name;
            restartUnits = [ "container@ntfy.service" ];
          };
          # Bcrypt of the shared service password: the login
          "adguard/password_hash".restartUnits = [ "container@ntfy.service" ];
        }
        (lib.mkIf caddy.enable {
          "web_domain".sopsFile = config.modules.nixos.sops-nix.commonSopsFile;
        })
      ];

      # Declarative users and tokens; single quotes keep systemd from expanding the `$`s
      templates."ntfy/env" = {
        owner = user.name;
        restartUnits = [ "container@ntfy.service" ];
        content = ''
          NTFY_AUTH_USERS='${userName}:${placeholder."adguard/password_hash"}:admin'
          NTFY_AUTH_TOKENS='${userName}:${placeholder."ntfy/token"}:server'
        ''
        + lib.optionalString caddy.enable ''
          NTFY_BASE_URL=https://ntfy.${placeholder."web_domain"}${caddy.externalPortSuffix}
        '';
      };
    };

    containers.ntfy = {
      bindMounts.${envFile}.isReadOnly = true;

      config = {
        networking.firewall.allowedTCPPorts = [ cfg.containerPort ];

        services.ntfy-sh = {
          enable = true;
          environmentFile = envFile;
          settings = {
            # Overridden by NTFY_BASE_URL behind Caddy
            base-url = "http://${cfg.address}:${toString cfg.containerPort}";
            listen-http = ":${toString cfg.containerPort}";
            auth-default-access = "deny-all";
            enable-login = true;
            require-login = true;
            behind-proxy = true;
            proxy-trusted-hosts = bridge.ipv4.host;
          };
        };

        # Shared container UID: DynamicUser can't own the bind mount
        systemd.services.ntfy-sh.serviceConfig = {
          DynamicUser = lib.mkForce false;
          User = user.name;
          Group = user.group;
        };
      };
    };

    modules.nixos.caddy = lib.mkIf caddy.enable {
      virtualHosts.ntfy = {
        originHost = cfg.address;
        originPort = cfg.containerPort;
        # Web app login; apps send credentials with every request
        loginPaths = [ "/v1/account/token" ];
        extraConfig = ''
          header Content-Security-Policy "default-src 'self'; script-src 'self'; style-src 'self' 'unsafe-inline'; img-src 'self' data: blob:; font-src 'self' data:; connect-src 'self' wss:; worker-src 'self'; manifest-src 'self'; object-src 'none'; frame-ancestors 'none'; form-action 'self'; base-uri 'self';"
        '';
      };
    };
  })
]
