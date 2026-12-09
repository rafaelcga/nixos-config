{
  config,
  lib,
  hmConfig,
  ...
}:
{
  # System-wide, the Papirus variant catppuccin/nix sets as the user's GTK icon theme
  config = lib.mkIf config.modules.nixos.papirus.enable {
    modules.nixos.papirus.package = hmConfig.gtk.iconTheme.package;
  };
}
