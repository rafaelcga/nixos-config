{
  flake.modules.nixos.containers =
    { config, lib, ... }:
    let
      cfg = config.modules.nixos.containers.services.navidrome;
      inherit (config.modules.nixos.containers) user mediaDir bridge;

      musicDir = "/media/Music";
    in
    lib.mkMerge [
      {
        modules.nixos.containers.services.navidrome = {
          uid = 16;
          containerPort = 4533;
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
            extraConfig = ''
              request_header -True-Client-IP
              request_header -X-Real-IP
              request_header -Remote-User
              header Content-Security-Policy "default-src 'self'; script-src 'self' 'unsafe-inline'; style-src 'self' 'unsafe-inline'; img-src 'self' data: blob: https:; media-src 'self' blob:; font-src 'self' data:; connect-src 'self'; worker-src 'self' blob:; manifest-src 'self'; object-src 'none'; frame-ancestors 'self'; form-action 'self'; base-uri 'self';"
            '';
          };
        };
      }
      (lib.mkIf cfg.enable {
        containers.navidrome.config = {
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
