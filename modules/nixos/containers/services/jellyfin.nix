{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.modules.nixos.containers.services.jellyfin;
  inherit (config.modules.nixos.containers) user mediaDir;

  # Catppuccin bundled: the port's stylesheets (what jellyfin.catppuccin.com serves)
  # inlined, XML-escaped, as the custom CSS
  branding =
    let
      inherit (config.modules.nixos.catppuccin) flavor accent;
      themes = "${pkgs.local.catppuccin-jellyfin}/share/catppuccin-jellyfin";
      accentCss = pkgs.writeText "jellyfin-accent.css" ''
        :root {
          --main-color: var(--${accent});
        }
      '';
    in
    pkgs.runCommand "jellyfin-branding.xml" { } ''
      {
        echo '<?xml version="1.0" encoding="utf-8"?>'
        echo '<BrandingOptions xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance" xmlns:xsd="http://www.w3.org/2001/XMLSchema">'
        echo '  <LoginDisclaimer />'
        echo '  <CustomCss>'
        cat ${themes}/theme.css ${themes}/catppuccin-${flavor}.css ${accentCss} \
          | sed 's/&/\&amp;/g; s/</\&lt;/g; s/>/\&gt;/g'
        echo '  </CustomCss>'
        echo '  <SplashscreenEnabled>false</SplashscreenEnabled>'
        echo '</BrandingOptions>'
      } >$out
    '';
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
        extraConfig = ''
          header Content-Security-Policy "default-src https: data: blob: http://image.tmdb.org; style-src 'self' 'unsafe-inline'; script-src 'self' 'unsafe-inline' https://www.gstatic.com/cv/js/sender/v1/cast_sender.js https://www.youtube.com blob:; worker-src 'self' blob:; connect-src 'self'; object-src 'none'; frame-ancestors 'self'"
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
            openFirewall = true;

            inherit (cfg) dataDir;
            configDir = "${cfg.dataDir}/config";
            cacheDir = "${cfg.dataDir}/cache";
            logDir = "${cfg.dataDir}/log";
          };

          systemd.services.jellyfin = {
            environment.LIBVA_DRIVER_NAME = config.environment.sessionVariables.LIBVA_DRIVER_NAME or null;
            # Reset on every start
            serviceConfig.ExecStartPre = [
              "${lib.getExe' pkgs.coreutils "install"} -m 640 ${branding} ${config.services.jellyfin.configDir}/branding.xml"
            ];
          };

          systemd.tmpfiles.settings."10-generate-jellyfin-config" = {
            "${config.services.jellyfin.configDir}".d = {
              inherit (user) user group;
              mode = "750";
            };
          };
        };
    };

  })
]
