# ThinkPad L14 Gen 2 (AMD), dual-booting Windows from the same disk
{
  modules.nixos = {
    # System
    networking.defaultInterface = "wlan0"; # Wi-Fi; iwd keeps the kernel's name
    # Hardware
    battery.enable = true;
    graphics = {
      enable = true;
      vendors = [ "amd" ];
    };
    printing = {
      enable = true;
      vendors = [ "brother" ];
    };
    # External modules
    disko.disks = {
      main = {
        device = "/dev/disk/by-id/nvme-SKHynix_HFS512GDE9X081N_CJ0CN78481110CO6V";
        isBootable = true;
        windowsSize = "100G"; # The rest, about 375 GiB, is for NixOS
      };
    };
    # Desktop
    cosmic.enable = true;
    # Features
    flatpak = {
      enable = true;
      packages = [
        "io.ente.auth"
        "org.telegram.desktop"
        "com.discordapp.Discord"
        "org.gnome.Calendar"
      ];
    };
    # Apps
    sonora.enable = true;
    uv.enable = true;
  };
}
