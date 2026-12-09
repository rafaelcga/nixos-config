{
  config,
  lib,
  pkgs,
  userName,
  ...
}:
let
  inherit (config.modules.nixos.catppuccin) flavor accent themeName;

  # Path literals: only these files become build inputs
  nixLogoPath = ../../../../resources/splash/nix-snowflake-rainbow-pastel.png;
  splashPreview = ../../../../resources/splash/preview.png;
in
{
  config = lib.mkMerge [
    {
      # Only the selected theme, with the Nix logo on the splash screen
      nixpkgs.overlays = [
        (final: prev: {
          catppuccin-kde =
            (prev.catppuccin-kde.override {
              flavour = [ flavor ];
              accents = [ accent ];
            }).overrideAttrs
              (oldAttrs: {
                postInstall = (oldAttrs.postInstall or "") + ''
                  theme_dir="${themeName}"
                  contents_dir="$out/share/plasma/look-and-feel/$theme_dir/contents"
                  cp ${nixLogoPath} $contents_dir/splash/images/Logo.png
                  cp ${splashPreview} $contents_dir/previews/splash.png
                '';
              });
        })
      ];
    }
    (lib.mkIf config.modules.nixos.plasma.enable {
      home-manager.users.${userName}.qt = {
        enable = true;
        platformTheme = {
          name = "kde";
          package = with pkgs; [
            catppuccin-kde
            catppuccin-kvantum
            catppuccin-qt5ct
          ];
        };
        style.name = "kvantum";
      };
    })
  ];
}
