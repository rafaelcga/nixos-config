{ pkgs, ... }:
{
  modules.nixos = {
    # System
    scheduler.mode = "Gaming";
    networking.defaultInterface = "wlan0"; # Wi-Fi; the Ethernet port (enp8s0) is unused
    fonts.enable = true;
    # Hardware
    audio.enable = true;
    graphics = {
      enable = true;
      enable32Bit = true;
      vendors = [
        "amd"
        "nvidia"
      ];
    };
    printing = {
      enable = true;
      vendors = [ "brother" ];
    };
    # External modules
    disko.disks = {
      main = {
        device = "/dev/disk/by-id/nvme-KIOXIA-EXCERIA_PLUS_G3_SSD_4EAKF0X9Z0EA";
        format = "ext4";
        isBootable = true;
      };
    };
    # Desktop
    cosmic.enable = true;
    # plasma.enable = true;
    # Theming
    cursor.enable = true;
    papirus.enable = true;
    # Features
    flatpak = {
      enable = true;
      packages = [
        "it.mijorus.gearlever"
        "io.ente.auth"
        "org.telegram.desktop"
        "com.discordapp.Discord"
        "com.vysp3r.ProtonPlus"
        "org.kde.krita"
        "org.gnome.Calendar"
      ];
    };
    # Apps
    sonora.enable = true;
    tor-browser.enable = true; # Amnesic and sandboxed, through public relays
    steam = {
      enable = true;
      protonWayland.enable = true;
      preferNonDefaultGpu = false; # Monitors are on the NVIDIA card
    };
    uv.enable = true;
    # Services
    llama-cpp = {
      enable = true; # Local LLM for Zed
      model.vision = true; # Needed for images in Zed agent panels
    };
    open-webui.enable = true; # Chat UI for llama-cpp, on http://127.0.0.1:8013
  };

  # Native NixOS modules and stand-alone configurations
  hardware.opentabletdriver.enable = true;

  programs.appimage = {
    enable = true;
    binfmt = true;
  };

  environment.systemPackages = with pkgs; [
    google-chrome
    proton-vpn-cli
  ];

  # Windows has its own ESP on another disk: chainloaded by a non-interactive EDK2 shell
  boot.loader.systemd-boot.windows."11" = {
    title = "Windows 11";
    efiDeviceHandle = "FS0";
  };
}
