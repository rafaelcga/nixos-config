{
  flake.modules.nixos.containers =
    {
      config,
      lib,
      ...
    }:
    let
      userName = config.modules.nixos.user.name;
      cfg = config.modules.nixos.containers.services.ntfy;
      inherit (config.modules.nixos.containers) bridge;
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
          sharedUserServices = [ "ntfy-sh" ];
          secrets = {
            # Publishing token (`tk_` + 29 chars), readable by publishing containers
            "ntfy/token".owner = "container";
            # Bcrypt of the shared service password (also AdGuard's): the login
            "passwords/services_bcrypt" = { };
          };
          # Declarative users and tokens; single quotes keep systemd from expanding the `$`s
          templates."ntfy/env" = {
            owner = "container";
            content = ''
              NTFY_AUTH_USERS='${userName}:${placeholder."passwords/services_bcrypt"}:admin'
              NTFY_AUTH_TOKENS='${userName}:${placeholder."ntfy/token"}:server'
            ''
            + lib.optionalString caddy.enable ''
              NTFY_BASE_URL=https://ntfy.${placeholder."web_domain"}${caddy.externalPortSuffix}
            '';
          };
          caddy.ntfy = {
            # Web app login; apps send credentials with every request
            loginPaths = [ "/v1/account/token" ];
            extraConfig = ''
              header Content-Security-Policy "default-src 'self'; script-src 'self'; style-src 'self' 'unsafe-inline'; img-src 'self' data: blob:; font-src 'self' data:; connect-src 'self' wss:; worker-src 'self'; manifest-src 'self'; object-src 'none'; frame-ancestors 'none'; form-action 'self'; base-uri 'self';"
            '';
          };
        };
      }
      (lib.mkIf cfg.enable {
        containers.ntfy = {
          config = {
            services.ntfy-sh = {
              enable = true;
              environmentFile = envFile;
              settings = {
                # Overridden by NTFY_BASE_URL behind Caddy
                base-url = cfg.url;
                listen-http = ":${toString cfg.containerPort}";
                auth-default-access = "deny-all";
                enable-login = true;
                require-login = true;
                behind-proxy = true;
                proxy-trusted-hosts = bridge.ipv4.host;
              };
            };
          };
        };

      })
    ];
}
