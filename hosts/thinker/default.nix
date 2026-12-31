# ThinkPad L14 Gen 2 (AMD), dual-booting Windows from the same disk
{
  modules.nixos = {
    # System
    networking.defaultInterface = "wlan0"; # Wi-Fi; iwd keeps the kernel's name
    fonts.enable = true;
    # Hardware
    audio.enable = true;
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
        format = "ext4";
        isBootable = true;
        windowsSize = "100G"; # The rest, about 375 GiB, is for NixOS
      };
    };
    # Desktop
    cosmic.enable = true;
    # Theming
    cursor.enable = true;
    papirus.enable = true;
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

  # As Windows does: else each system shifts the other's clock
  time.hardwareClockInLocalTime = true;

  # Windows needs no boot entry: systemd-boot finds its bootloader in the shared ESP
}
