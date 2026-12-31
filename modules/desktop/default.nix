{
  flake.modules.nixos.desktop =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      userName = config.modules.nixos.user.name;
      inherit (config.modules.nixos) cosmic plasma;
    in
    {
      # Shared by every desktop
      config = lib.mkIf (cosmic.enable || plasma.enable) {
        modules.nixos = {
          audio.enable = lib.mkDefault true;
          cursor.enable = lib.mkDefault true;
          fonts.enable = lib.mkDefault true;
          papirus.enable = lib.mkDefault true;
        };

        programs.partition-manager.enable = true;

        # The desktops' terminal (Plasma's kdeglobals names it), installed by Home Manager
        home-manager.users.${userName}.modules.home-manager.ghostty.enable = lib.mkDefault true;

        environment = {
          systemPackages = with pkgs; [
            haruna
            wl-clipboard # For terminal apps to copy with (gh, micro...)
          ];

          sessionVariables.NIXOS_OZONE_WL = "1"; # Hint Electron apps to use Wayland
        };
      };
    };
}
