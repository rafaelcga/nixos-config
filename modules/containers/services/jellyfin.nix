{
  flake.modules.nixos.containers =
    { config, lib, ... }:
    let
      cfg = config.modules.nixos.containers.services.jellyfin;
      inherit (config.modules.nixos.containers) user mediaDir;
    in
    lib.mkMerge [
      {
        modules.nixos.containers.services.jellyfin = {
          uid = 4;
          containerPort = 8096;
          dataDir = "/var/lib/jellyfin";
          gpuPassthrough = lib.mkDefault true;
          userMounts."/media" = {
            hostPath = mediaDir;
            isReadOnly = true;
          };
          # Rebuilt by Jellyfin
          excludeFromBackup = [
            "cache/**"
            "log/**"
          ];
          caddy.jellyfin = {
            loginPaths = [
              "/Users/AuthenticateByName"
              "/Users/AuthenticateWithQuickConnect"
            ];
            # gstatic: the Cast loader pulls versioned senders from its eureka/ path
            extraConfig = ''
              header Content-Security-Policy "default-src https: data: blob: http://image.tmdb.org; style-src 'self' 'unsafe-inline'; script-src 'self' 'unsafe-inline' https://www.gstatic.com https://www.youtube.com blob:; worker-src 'self' blob:; connect-src 'self'; object-src 'none'; frame-ancestors 'self'"
              header -X-Frame-Options
            '';
          };
        };
      }
      (lib.mkIf cfg.enable {
        containers.jellyfin = {
          config =
            { config, ... }:
            {
              services.jellyfin = {
                enable = true;
                inherit (user) user group;

                inherit (cfg) dataDir;
                configDir = "${cfg.dataDir}/config";
                cacheDir = "${cfg.dataDir}/cache";
                logDir = "${cfg.dataDir}/log";
              };

              systemd.services.jellyfin.environment.LIBVA_DRIVER_NAME =
                config.environment.sessionVariables.LIBVA_DRIVER_NAME or null;

              systemd.tmpfiles.settings."10-generate-jellyfin-config" = {
                "${config.services.jellyfin.configDir}".d = {
                  inherit (user) user group;
                  mode = "750";
                };
              };
            };
        };

      })
    ];
}
