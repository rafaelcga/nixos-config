# ASUS ROG Strix G15 (2021), G513QM: Ryzen 5000 and an RTX 3060, with the screen on the AMD GPU.
# The other SSD (KIOXIA) is for Windows, with its own ESP: chosen in the firmware's boot menu
{
  modules.nixos = {
    # System
    boot.configurationLimit = 5; # Both GPUs' firmware in each initrd: 10 could fill the ESP (1 GiB)
    # Uses every core: `Auto` packs light work on a few so the rest sleep deeply, which is off here (see below)
    scheduler.mode = "Gaming";
    networking.defaultInterface = "wlan0"; # Wi-Fi; iwd keeps the kernel's name
    # Hardware
    asus.enable = true; # Lights, fans, power profiles and charge limit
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

  # Deeper CPU sleep states freeze the laptop. Also off in the firmware (hidden `Global C-state Control`), but
  # a BIOS update or reset can turn them back on, so keep this
  boot.kernelParams = [ "processor.max_cstate=1" ];

  # The NVIDIA GPU sleeps until an app asks for it: Steam, or `nvidia-offload <app>`
  hardware.nvidia = {
    dynamicBoost.enable = true; # Up to 130 W when the CPU has power to spare, not 115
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

  # Else COSMIC's power daemon (system76-power) takes the GPU for the only one, and keeps it awake
  environment.etc."prime-discrete".text = "on-demand\n";

  # Over the 50M of `cachyos-settings`, which holds few boots: too little to trace the freezes
  services.journald.settings.Journal.SystemMaxUse = "500M";
}
