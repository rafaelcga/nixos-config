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
      themes = "${pkgs.local.catppuccin-jellyfin}/share/catppuccin-jellyfin";

      # Jellyfin's logo (jellyfin-ux@69a2b7b branding/SVG) rendered over the stock PNGs,
      # which the web client loads by hashed names; gradient: the accent and the accent whose
      # OKLCH hue is nearest the stock step (#aa5cc3 → #00a4dc: 86°), either way (mauve → sapphire)
      jellyfinWeb =
        let
          accents = lib.filter (c: c.accent) (lib.attrValues palette.colors);
          first = palette.colors.${accent};
          abs = x: if x < 0 then -x else x;
          hueGap =
            c:
            let
              d = abs (c.oklch.h - first.oklch.h);
            in
            if d > 180 then 360 - d else d;
          miss = c: abs (hueGap c - 86);
          second = lib.foldl' (best: c: if miss c < miss best then c else best) first accents;
        in
        pkgs.runCommand pkgs.jellyfin-web.name
          {
            inherit (pkgs.jellyfin-web) meta;
            nativeBuildInputs = [ pkgs.librsvg ];
          }
          ''
            # Copies, not symlinks: Jellyfin serves a symlink truncated to the length of its target path
            cp -r --no-preserve=mode ${pkgs.jellyfin-web} $out
            render() {
              png=$(echo $out/share/jellyfin-web/$1.*.png)
              rm "$png"
              sed -e 's/#aa5cc3/${first.hex}/Ig' -e 's/#00a4dc/${second.hex}/Ig' \
                ${../../../resources/jellyfin}/$1.svg \
                | rsvg-convert -w $2 -h $3 -o "$png"
            }
            render icon-transparent 536 536
            render banner-light 1302 378
            render banner-dark 1302 378
          '';

      # Only the wrapper, repointed: overriding jellyfin-web would rebuild jellyfin from source
      jellyfin = pkgs.runCommand pkgs.jellyfin.name { inherit (pkgs.jellyfin) meta; } ''
        mkdir -p $out/bin
        sed 's|${pkgs.jellyfin-web}|${jellyfinWeb}|' ${lib.getExe pkgs.jellyfin} >$out/bin/jellyfin
        chmod +x $out/bin/jellyfin
        # Fail loudly if upstream stops passing --webdir through the wrapper
        grep -q ${jellyfinWeb} $out/bin/jellyfin
      '';

      overrides = pkgs.writeText "jellyfin-catppuccin-overrides.css" ''
        :root {
          --main-color: var(--${accent});
        }

        /* The device's sans-serif and monospace (the system's, on NixOS); doubled :root
           outranks the per-language html rules */
        html:root:root {
          font-family: sans-serif;
        }

        .textarea-mono {
          font-family: monospace;
        }

        /* The React header (MUI AppBar) fills once scrolled; the port only themes .skinHeader */
        .MuiAppBar-colorDefault {
          color: var(--main-text) !important;
          background-color: var(--second-background) !important;
          background-image: none !important;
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
          cat ${themes}/theme.css ${themes}/catppuccin-${flavor}.css ${overrides} \
            | sed 's/&/\&amp;/g; s/</\&lt;/g; s/>/\&gt;/g'
          echo '  </CustomCss>'
          echo '  <SplashscreenEnabled>false</SplashscreenEnabled>'
          echo '</BrandingOptions>'
        } >$out
      '';
    in
    {
      config = lib.mkIf config.modules.nixos.containers.services.jellyfin.enable {
        # Recolored under the stock hashed names, which Jellyfin serves with no Cache-Control and a
        # 1970 Last-Modified: browsers would keep the old logo for years instead of checking its ETag
        modules.nixos.caddy.virtualHosts.jellyfin.extraConfig =
          lib.mkIf config.modules.nixos.caddy.enable ''
            @logo path_regexp (?i)^/web/(icon-transparent|banner-(light|dark))\.[0-9a-f]+\.png$
            header @logo Cache-Control no-cache
          '';

        containers.jellyfin.config =
          { config, ... }:
          {
            services.jellyfin.package = jellyfin;

            # Reset on every start
            systemd.services.jellyfin.serviceConfig.ExecStartPre = [
              "${lib.getExe' pkgs.coreutils "install"} -m 640 ${branding} ${config.services.jellyfin.configDir}/branding.xml"
            ];
          };
      };
    };
}
