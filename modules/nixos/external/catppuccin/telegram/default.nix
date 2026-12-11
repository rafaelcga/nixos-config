{
  config,
  lib,
  pkgs,
  userName,
  ...
}:
let
  inherit (config.catppuccin) flavor accent;
  inherit (config.modules.nixos.catppuccin) palette;
  inherit (config.modules.nixos) flatpak;

  name = "catppuccin-${flavor}-${accent}";
  colors = lib.mapAttrs (_: color: color.hex) palette.colors // {
    accent = palette.colors.${accent}.hex;
  };

  # Fails on a placeholder left unrendered (a colour the palette doesn't have) or
  # an entry without its `;`, which makes Telegram reject the whole file
  theme =
    pkgs.runCommand "${name}.tdesktop-palette"
      {
        text = lib.replaceStrings (map (n: "@${n}@") (lib.attrNames colors)) (lib.attrValues colors) (
          builtins.readFile ./catppuccin.tdesktop-palette
        );
        passAsFile = [ "text" ];
      }
      ''
        if grep -n '@[a-z0-9]*@' "$textPath" ||
          grep -nE '^[A-Za-z0-9_]+:' "$textPath" | grep -vE '^[0-9]+:[A-Za-z0-9_]+: *#?[A-Za-z0-9_]+;'; then
          exit 1
        fi
        cp "$textPath" $out
      '';

  telegram =
    flatpak.enable && lib.elem "org.telegram.desktop" (map (p: p.appId or p) flatpak.packages);
in
{
  # Telegram keeps the applied theme in its own data: import this file once in
  # Settings > Chat Settings > ⋮ > Create new theme > Create > ⋮ > Import theme (again when
  # flavor or accent change)
  config = lib.mkIf telegram {
    home-manager.users.${userName}.xdg.dataFile."telegram-themes/${name}.tdesktop-palette".source =
      theme;
  };
}
