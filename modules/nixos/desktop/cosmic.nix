{
  config,
  lib,
  pkgs,
  userName,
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

    # cosmic-settings-daemon only selects adw-gtk3 (which its GTK 3 colour exports
    # target) when it is under /usr/share/themes. GTK 4 is left unmanaged: the
    # daemon writes its gtk.css
    home-manager.users.${userName}.gtk = {
      enable = true;
      gtk3.theme = {
        name = "adw-gtk3-dark";
        package = pkgs.adw-gtk3;
      };
    };

    # The daemon exposes its GTK exports to Flatpaks through `flatpak override`,
    # which nix-flatpak prunes: declare them instead
    services.flatpak = lib.mkIf config.modules.nixos.flatpak.enable {
      packages = [ "org.gtk.Gtk3theme.adw-gtk3-dark" ];
      overrides.settings.global.Context.filesystems = [
        "xdg-config/gtk-3.0:ro"
        "xdg-config/gtk-4.0:ro"
      ];
    };
  };
}
