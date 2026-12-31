# ASUS ROG Strix G15 (2021), G513QM: Ryzen 5000 and an RTX 3060, with the screen on the AMD GPU.
# The other SSD (KIOXIA) is for Windows, with its own ESP: chosen in the firmware's boot menu
{
  modules.nixos = {
    # System
    boot.configurationLimit = 5; # Both GPUs' firmware in each initrd: 10 could fill the ESP (1 GiB)
    networking.defaultInterface = "enp2s0"; # Ethernet: the Wi-Fi card is disabled below
    # Hardware
    battery.enable = true;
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
        device = "/dev/disk/by-id/nvme-HFM001TD3JX013N_CY0CN03071190CI29";
        isBootable = true;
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
        "com.vysp3r.ProtonPlus"
        "org.gnome.Calendar"
      ];
    };
    # Apps
    sonora.enable = true;
    steam = {
      enable = true;
      protonWayland.enable = true;
    };
    uv.enable = true;
  };

  # The Wi-Fi card (Intel AX200) freezes the laptop. Bluetooth is on the same card
  boot.kernelParams = [ "module_blacklist=iwlwifi,btusb" ];

  # The NVIDIA GPU sleeps until an app asks for it: Steam, or `nvidia-offload <app>`
  hardware.nvidia = {
    powerManagement = {
      enable = true; # Keeps its memory through suspend
      finegrained = true;
    };
    prime = {
      offload = {
        enable = true;
        enableOffloadCmd = true;
      };
      # With both SSDs in: the AMD one is on bus 5 with just one
      amdgpuBusId = "PCI:6:0:0";
      nvidiaBusId = "PCI:1:0:0";
    };
  };
}
