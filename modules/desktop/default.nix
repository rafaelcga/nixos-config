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
        programs.partition-manager.enable = true;

        # The desktops' terminal (Plasma's kdeglobals names it), installed by Home Manager
        home-manager.users.${userName}.modules.home-manager.ghostty.enable = lib.mkDefault true;

        environment = {
          systemPackages = [ pkgs.haruna ];

          sessionVariables = {
            NIXOS_OZONE_WL = "1"; # Hint Electron apps to use Wayland
            GSK_RENDERER = "gl"; # Fix GTK not rendering when using Vulkan
          };
        };
      };
    };
}
