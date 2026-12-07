{
  config,
  lib,
  pkgs,
  ...
}:
let
  inherit (config.modules.nixos) cosmic plasma;
in
{
  imports = [
    ./cosmic.nix
    ./plasma.nix
  ];

  # Shared by every desktop
  config = lib.mkIf (cosmic.enable || plasma.enable) {
    programs.partition-manager.enable = true;

    environment = {
      systemPackages = with pkgs; [
        ghostty
        haruna
      ];

      sessionVariables = {
        NIXOS_OZONE_WL = "1"; # Hint Electron apps to use Wayland
        GSK_RENDERER = "gl"; # Fix GTK not rendering when using Vulkan
      };
    };
  };
}
