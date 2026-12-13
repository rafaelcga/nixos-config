{
  flake.modules.nixos.catppuccin =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      inherit (config.catppuccin) flavor accent;
      inherit (config.modules.nixos.catppuccin) palette;
      hex = name: palette.colors.${name}.hex;
      inherit (palette.colors.${accent}) rgb;
      css = "${pkgs.local.theme-park}/share/theme-park/css";

      overrides = pkgs.writeText "qbittorrent-catppuccin-overrides.css" ''
        /* The theme options hardcode a blue accent */
        :root {
          --accent-color: ${toString rgb.r}, ${toString rgb.g}, ${toString rgb.b};
          --link-color-hover: ${hex accent};
        }

        /* qBittorrent's own palette, used by newer elements (e.g. the sticky table
           header) that the theme.park base predates; both colour schemes */
        :root,
        :root.dark {
          --color-text-default: ${hex "text"};
          --color-text-disabled: ${hex "overlay0"};
          --color-background-primary: ${hex "base"};
          --color-background-popup: ${hex "mantle"};
          --color-background-default: ${hex "surface0"};
          --color-border-default: ${hex "surface1"};
          color-scheme: ${if palette.dark then "dark" else "light"};
        }

        /* The device's sans-serif and monospace (the system's, on NixOS), over the WebUI's
           and the base's (some !important) */
        :root body,
        :root body :not(pre, pre *) {
          font-family: sans-serif !important;
        }

        :root pre {
          font-family: monospace !important;
        }
      '';
    in
    {
      # Through theme.park (the port's WebUI route, like its Docker mod): the running
      # version's WebUI, served as alternative UI with the stylesheet bundled
      config = lib.mkIf config.modules.nixos.containers.services.qbittorrent.enable {
        containers.qbittorrent.config =
          { config, ... }:
          let
            webui = pkgs.runCommand "qbittorrent-webui-catppuccin" { } ''
              mkdir $out
              cp -r --no-preserve=mode ${config.services.qbittorrent.package.src}/src/webui/www/{private,public} $out

              {
                cat ${css}/defaults/{placeholders,transparent}.css
                grep -v '^@import' ${css}/base/qbittorrent/qbittorrent-base.css
                cat ${css}/community-theme-options/catppuccin-${flavor}.css ${overrides}
              } >$out/public/css/catppuccin.css
              cp $out/public/css/catppuccin.css $out/private/css/

              find $out -name '*.html' -exec \
                sed -i 's|</body>|<link rel="stylesheet" href="/css/catppuccin.css"></body>|' {} +
            '';
          in
          {
            services.qbittorrent.serverConfig.Preferences.WebUI = {
              AlternativeUIEnabled = true;
              RootFolder = "${webui}";
            };
          };
      };
    };
}
