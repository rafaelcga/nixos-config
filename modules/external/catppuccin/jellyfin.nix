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

      # Jellyfin's logo (jellyfin-ux@69a2b7b branding/SVG) rendered over the stock images and icons,
      # under their stock names; gradient: the accent and the accent whose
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
            nativeBuildInputs = [
              pkgs.librsvg
              pkgs.icoutils
            ];
          }
          ''
            # Copies, not symlinks: Jellyfin serves a symlink truncated to the length of its target path
            cp -r --no-preserve=mode ${pkgs.jellyfin-web} $out
            cd $out/share/jellyfin-web
            svg() {
              sed -e 's/#aa5cc3/${first.hex}/Ig' -e 's/#00a4dc/${second.hex}/Ig' \
                ${../../../resources/jellyfin}/$1.svg
            }
            # Overwrites the stock file in place: index.html, manifest.json and the bundles name it
            render() {
              [ -f "$4" ] || { echo "no stock $4" >&2; exit 1; }
              svg $1 | rsvg-convert -w $2 -h $3 -o "$4"
            }
            render icon-transparent 536 536 icon-transparent.*.png
            render banner-light 1302 378 banner-light.*.png
            render banner-dark 1302 378 banner-dark.*.png
            render icon-transparent 440 440 notificationicon.*.png
            render icon-transparent 180 180 touchicon.*.png
            render icon-transparent 144 144 touchicon144.*.png
            render icon-transparent 180 180 favicons/touchicon.png
            for s in 72 114 144 512; do
              render icon-transparent $s $s favicons/touchicon$s.png
            done
            for s in 16 32 48; do
              svg icon-transparent | rsvg-convert -w $s -h $s -o $TMPDIR/$s.png
            done
            ico=$(echo favicon.*.ico)
            [ -f "$ico" ]
            icotool -c -o "$ico" $TMPDIR/{16,32,48}.png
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
            @logo path_regexp (?i)^/web/(favicons/)?(icon-transparent|banner-(light|dark)|notificationicon|touchicon[0-9]*|favicon)(\.[0-9a-f]+)?\.(png|ico)$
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
