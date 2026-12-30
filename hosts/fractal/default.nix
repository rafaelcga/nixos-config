{ pkgs, ... }:
{
  imports = [ ./scarlett-driver.nix ];

  modules.nixos = {
    # System
    scheduler.mode = "Gaming";
    boot.configurationLimit = 4; # The ESP (599 MiB) can't hold 5 distinct kernels and initrds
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
    tor-browser.enable = true; # In disposable Whonix VMs
    steam = {
      enable = true;
      protonWayland.enable = true;
      preferNonDefaultGpu = false; # Monitors are on the NVIDIA card
    };
    uv.enable = true;
    # Services
    llama-cpp = {
      enable = true; # Local LLM for Zed, with a chat UI on http://127.0.0.1:8012
      vision = true; # Needed for images in Zed agent panels
    };
  };

  # Native NixOS modules and stand-alone configurations
  hardware.opentabletdriver.enable = true;

  # NVIDIA's EGL driver (620.85.02) crashes Telegram's webviews when they play video, e.g. adding
  # a video sticker: skip WebKit's GL video sink. Drop once a newer driver plays them without it.
  services.flatpak.overrides.settings."org.telegram.desktop".Environment.WEBKIT_GST_DISABLE_GL_SINK =
    "1";

  # Over the 50M of `cachyos-settings`, which only holds about two boots
  services.journald.settings.Journal.SystemMaxUse = "500M";

  programs.appimage = {
    enable = true;
    binfmt = true;
  };

  environment.systemPackages = with pkgs; [
    # Audio interface
    alsa-scarlett-gui
    # Gaming
    umu-launcher
    # Internet
    google-chrome
    proton-vpn-cli
    # Office
    euro-office-desktopeditors
  ];

  # Windows has its own ESP on another disk: chainloaded by a non-interactive EDK2 shell
  boot.loader.systemd-boot.windows."11" = {
    title = "Windows 11";
    efiDeviceHandle = "FS0";
  };
}
