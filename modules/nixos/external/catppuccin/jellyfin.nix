{
  config,
  lib,
  pkgs,
  ...
}:
let
  inherit (config.modules.nixos.catppuccin) flavor accent;
  themes = "${pkgs.local.catppuccin-jellyfin}/share/catppuccin-jellyfin";
  accentCss = pkgs.writeText "jellyfin-accent.css" ''
    :root {
      --main-color: var(--${accent});
    }
  '';

  # The port's stylesheets (what jellyfin.catppuccin.com serves) inlined, XML-escaped,
  # as the custom CSS
  branding = pkgs.runCommand "jellyfin-branding.xml" { } ''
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
{
  config = lib.mkIf config.modules.nixos.containers.services.jellyfin.enable {
    containers.jellyfin.config =
      { config, ... }:
      {
        # Reset on every start
        systemd.services.jellyfin.serviceConfig.ExecStartPre = [
          "${lib.getExe' pkgs.coreutils "install"} -m 640 ${branding} ${config.services.jellyfin.configDir}/branding.xml"
        ];
      };
  };
}
