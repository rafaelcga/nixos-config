{
  flake.modules.nixos.catppuccin =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      userName = config.modules.nixos.user.name;
      inherit (config.catppuccin) flavor accent;
      inherit (config.modules.nixos.catppuccin) palette;
      inherit (config.modules.nixos) flatpak;

      name = "catppuccin-${flavor}-${accent}";
      # `a` moved `t` of the way towards `b`, as #rrggbb
      mix =
        a: b: t:
        let
          channel =
            c:
            lib.toLower (
              lib.fixedWidthString 2 "0" (
                lib.toHexString (
                  builtins.floor (palette.colors.${a}.rgb.${c} * (1 - t) + palette.colors.${b}.rgb.${c} * t + 0.5)
                )
              )
            );
        in
        "#${
          lib.concatMapStrings channel [
            "r"
            "g"
            "b"
          ]
        }";

      colors = lib.mapAttrs (_: color: color.hex) palette.colors // {
        accent = palette.colors.${accent}.hex;
        accentOver = mix accent "overlay0" 0.35;
        accentRipple = mix accent "overlay0" 0.5;
        # Bubbles stand above the crust chat background: surfaces in dark flavours,
        # base in light ones, whose surfaces are darker than it
        bubbleIn = palette.colors.${if palette.dark then "surface0" else "base"}.hex;
        bubbleInSelected = palette.colors.${if palette.dark then "surface1" else "surface0"}.hex;
        bubbleOut = mix "base" accent 0.2;
        bubbleOutSelected = mix "surface0" accent 0.25;
      };

      text = lib.replaceStrings (map (n: "@${n}@") (lib.attrNames colors)) (lib.attrValues colors) (
        builtins.readFile ./catppuccin.tdesktop-palette
      );

      # A zipped theme, so it carries a plain chat background: crust, the darkest, as in
      # Telegram's Night. A bare palette keeps Telegram's default wallpaper. Fails on a
      # placeholder left unrendered (a colour the palette doesn't have) or an entry
      # without its `;`, which makes Telegram reject the whole file
      theme =
        pkgs.runCommand "${name}.tdesktop-theme"
          {
            nativeBuildInputs = [
              pkgs.imagemagick
              pkgs.zip
            ];
            inherit text;
            passAsFile = [ "text" ];
            # What the file holds, without store paths: the Windows bundle's fingerprint
            passthru.content = text + colors.crust;
          }
          ''
            if grep -n '@[A-Za-z0-9]*@' "$textPath" ||
              grep -nE '^[A-Za-z0-9_]+:' "$textPath" | grep -vE '^[0-9]+:[A-Za-z0-9_]+: *#?[A-Za-z0-9_]+;'; then
              exit 1
            fi
            cp "$textPath" colors.tdesktop-theme
            magick -size 64x64 'xc:${colors.crust}' tiled.png
            touch -d @1 colors.tdesktop-theme tiled.png
            zip -qX $out colors.tdesktop-theme tiled.png
          '';

      telegram =
        flatpak.enable && lib.elem "org.telegram.desktop" (map (p: p.appId or p) flatpak.packages);
    in
    {
      options.modules.nixos.catppuccin.telegram.theme = lib.mkOption {
        type = lib.types.package;
        default = theme;
        readOnly = true;
        description = "Telegram Desktop theme in the flavor and accent (also for the Windows bundle)";
      };

      # Telegram keeps the applied theme in its own data: apply this file once with
      # Settings > Chat Settings > Chat wallpaper > Choose from file, then "Keep changes"
      # (again when flavor or accent change). The theme editor's import reverts on close.
      # A theme can't carry fonts: pick the sans-serif one, which the Flatpak sees in
      # ~/.local/share/fonts, under Chat Settings > Font family
      config = lib.mkIf telegram {
        home-manager.users.${userName} =
          { config, lib, ... }:
          {
            # Copied, not linked: the document portal exports a link's target under the
            # target's name, so the path the file chooser hands Telegram doesn't exist
            home.activation.telegramCatppuccin = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
              run install -Dm644 ${theme} ${config.xdg.dataHome}/telegram-themes/${theme.name}
            '';
          };
      };
    };
}
