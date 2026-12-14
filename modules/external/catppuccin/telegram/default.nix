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

      color = import ../_color.nix lib;
      inherit (color) towards tint;
      c = lib.mapAttrs (_: color: color.rgb) palette.colors;
      named = lib.attrNames (
        lib.removeAttrs c [
          "text"
          "subtext1"
          "subtext0"
          "overlay2"
          "overlay1"
          "overlay0"
          "surface2"
          "surface1"
          "surface0"
          "base"
          "mantle"
          "crust"
        ]
      );

      # Backgrounds first; each tint stops where `text` drops below 6:1 (4.5:1 on
      # selections). Bubbles stand above the crust chat background (surface0 dark, base
      # light); Latte's outgoing bubble is tinted less to stay lighter than it
      bubbleIn = if palette.dark then c.surface0 else c.base;
      bubbleOut = tint c.text 6 (if palette.dark then 0.2 else 0.1) c.${accent} c.base;
      bubbleInSelected = tint c.text 4.5 0.35 c.${accent} bubbleIn;
      bubbleOutSelected = tint c.text 4.5 0.35 c.${accent} bubbleOut;

      # Where text is drawn: the active chat row is `bubbleOut`, hover rows surface0.
      # Selected messages get their own colours (Telegram's `*Selected` keys), so their
      # stronger tint doesn't wash out every other state
      surfaces = [
        c.base
        c.mantle
        c.crust
        c.surface0
        bubbleIn
        bubbleOut
      ];
      selected = [
        bubbleInSelected
        bubbleOutSelected
      ];
      # Colours move as little as reaches 4.5:1 (text) or 3:1 (icons, lines):
      # neutrals towards `text`; hues towards white (black in Latte), not to grey out
      ink = lib.genAttrs color.channels (_: if palette.dark then 255 else 0);
      hue = against: {
        text = towards ink 4.5 against;
        icon = towards ink 3 (against ++ [ c.surface1 ]);
      };
      neutral = against: {
        text = towards c.text 4.5 against;
        icon = towards c.text 3 against;
      };
      # Fills behind base-coloured text (badges, buttons, avatars): 4.5:1 with base;
      # in a selected message, also 3:1 against its bubble
      asFill = towards ink 4.5 [ c.base ];
      asFillSelected = v: towards ink 3 selected (asFill v);
      accentFill = asFill c.${accent};

      derived = {
        accent = c.${accent};
        accentText = (hue surfaces).text c.${accent};
        accentTextSelected = (hue selected).text c.${accent};
        accentIcon = (hue surfaces).icon c.${accent};
        accentIconSelected = (hue selected).icon c.${accent};
        inherit
          accentFill
          bubbleIn
          bubbleOut
          bubbleInSelected
          bubbleOutSelected
          ;
        accentFillSelected = asFillSelected c.${accent};
        accentOver = color.mix accentFill c.text 0.15;
        accentRipple = color.mix accentFill c.text 0.3;
        subtext = (neutral surfaces).text c.subtext0;
        subtextSelected = (neutral selected).text c.subtext0;
        subtextOver = (neutral surfaces).text c.subtext1;
        iconMuted = (neutral (surfaces ++ [ c.surface1 ])).icon c.overlay1;
        placeholder =
          (neutral [
            c.base
            c.mantle
            c.surface0
          ]).icon
            c.overlay1;
        placeholderActive =
          (neutral [
            c.base
            c.mantle
            c.surface0
          ]).icon
            c.overlay0;
        waveInactive =
          (neutral [
            bubbleIn
            bubbleOut
          ]).icon
            c.overlay1;
        waveInactiveSelected = (neutral selected).icon c.overlay1;
        # Also visible as a badge on the active chat row
        mutedFill = towards c.text 3 [ bubbleOut ] (towards c.text 4.5 [ c.base ] c.overlay1);
        skyFillSelected = asFillSelected c.sky;
      }
      // lib.concatMapAttrs (n: v: {
        "${n}Text" = (hue surfaces).text v;
        "${n}TextSelected" = (hue selected).text v;
        "${n}Fill" = asFill v;
      }) (lib.getAttrs named c);

      colors = lib.mapAttrs (_: v: v.hex) palette.colors // lib.mapAttrs (_: color.toHex) derived;

      text = lib.replaceStrings (map (n: "@${n}@") (lib.attrNames colors)) (lib.attrValues colors) (
        builtins.readFile ./catppuccin.tdesktop-palette
      );

      # Zipped, to carry a plain crust background (a bare palette keeps the wallpaper).
      # Fails on unrendered placeholders or entries missing `;` (Telegram rejects those)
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

      # Telegram keeps its own copy: apply this once (and on flavor/accent changes) via Chat
      # Settings > Chat wallpaper > Choose from file, "Keep changes" (the theme editor's
      # import reverts). Fonts aren't themable: pick one under Chat Settings > Font family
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
