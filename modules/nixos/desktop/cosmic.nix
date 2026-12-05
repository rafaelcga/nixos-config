{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.modules.nixos.cosmic;
in
{
  options.modules.nixos.cosmic = {
    enable = lib.mkEnableOption "Enable COSMIC Desktop Environment";
  };

  config = lib.mkIf cfg.enable {
    services = {
      displayManager.cosmic-greeter.enable = true;
      desktopManager.cosmic.enable = true;
      system76-scheduler.enable = lib.mkIf config.modules.nixos.cachyos-settings.enable false;
    };

    programs.partition-manager.enable = true;
    environment = {
      cosmic.excludePackages = with pkgs; [
        cosmic-term
        cosmic-player
        cosmic-store
      ];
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
