# Sonora's bundled Catppuccin theme, in the system's flavor and accent
{ inputs, ... }:
{
  flake.modules.homeManager.sonora =
    {
      config,
      lib,
      pkgs,
      osConfig,
      ...
    }:
    let
      inherit (osConfig.catppuccin) flavor accent;
      inherit (osConfig.modules.nixos.catppuccin) palette;

      hex = palette.colors.${accent}.hex;
      byte = n: lib.toLower (lib.fixedWidthString 2 "0" (lib.toHexString n));

      # Sonora's own hover: 25% towards white at b3 on dark flavors, 15% darker at d5 on Latte
      hover =
        let
          shift = c: if palette.dark then (3 * c + 257) / 4 else (85 * c + 50) / 100;
          inherit (palette.colors.${accent}) rgb;
        in
        "#${
          lib.concatMapStrings (c: byte (shift c)) [
            rgb.r
            rgb.g
            rgb.b
          ]
        }${if palette.dark then "b3" else "d5"}";

      # The bundled flavor with its mauve accent replaced; same id, so it takes its place
      bundled = lib.importJSON "${inputs.sonora}/assets/themes/catppuccin/${flavor}.json";
      theme = pkgs.writeText "sonora-catppuccin-${flavor}.json" (
        builtins.toJSON (
          lib.recursiveUpdate bundled {
            theme = {
              primary = hex;
              primary_hover = hover;
              progress_bar = hex;
              selection = hex;
              table_active = "${hex}33";
              table_active_border = hex;
            };
          }
        )
      );
    in
    lib.mkIf osConfig.modules.nixos.sonora.enable {
      programs.sonora.settings.appearance.theme = "catppuccin/${flavor}";

      # Copied, not linked: Sonora skips symlinks in its themes folder
      home.activation.sonoraCatppuccin = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
        run install -Dm644 ${theme} ${config.xdg.configHome}/sonora/themes/catppuccin/${flavor}.json
      '';
    };
}
