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
      cfg = config.modules.nixos.containers.services.ntfy;
      inherit (config.modules.nixos.containers) bridge;
      inherit (config.modules.nixos) caddy;
      inherit (config.sops) placeholder;

      envFile = config.sops.templates."ntfy/env".path;

      # Its one inline script, which picks light or dark before first paint; checked below
      themeScriptHash = "sha256-9d4JC8wVZyC61EJKsQlJYB49sj9Zrfv/y4SLp0E9hkg=";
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
              header Content-Security-Policy "default-src 'self'; script-src 'self' '${themeScriptHash}'; style-src 'self' 'unsafe-inline'; img-src 'self' data: blob:; font-src 'self' data:; connect-src 'self' wss:; worker-src 'self'; manifest-src 'self'; object-src 'none'; frame-ancestors 'none'; form-action 'self'; base-uri 'self';"
            '';
          };
        };
      }
      (lib.mkIf cfg.enable {
        # Fails the build when an ntfy update changes the script, instead of a blocked one at runtime
        system.checks = lib.optional caddy.enable (
          pkgs.runCommand "ntfy-csp-script-hash" { nativeBuildInputs = [ pkgs.python3 ]; } ''
            python3 - ${config.containers.ntfy.config.services.ntfy-sh.package.src}/web/index.html <<'PY'
            import base64, hashlib, re, sys
            found = ["sha256-" + base64.b64encode(hashlib.sha256(s.encode()).digest()).decode()
                     for s in re.findall(r"<script>(.*?)</script>", open(sys.argv[1]).read(), re.S)]
            sys.exit(None if found == ["${themeScriptHash}"] else f"ntfy's inline scripts are now {found}")
            PY
            touch $out
          ''
        );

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
