{
  flake.modules.nixos.catppuccin =
    { config, lib, ... }:
    let
      hmConfig = config.home-manager.users.${config.modules.nixos.user.name};
    in
    {
      # System-wide, the Papirus variant catppuccin/nix sets as the user's GTK icon theme
      config = lib.mkIf config.modules.nixos.papirus.enable {
        modules.nixos.papirus.package = hmConfig.gtk.iconTheme.package;
      };
    };
}
