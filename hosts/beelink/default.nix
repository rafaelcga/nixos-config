{
  modules.nixos = {
    # System
    scheduler.enable = false; # EEVDF enforces the background services' weight; scx_lavd doesn't
    networking = {
      staticIp = "192.168.1.2";
      defaultInterface = "enp1s0";
    };
    upgrade.enable = true;
    agent-access = {
      enable = true;
      authorizedKeys = [
        "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIHgZi98lEa4OO7lFxYWiBIu2oXoQDVwWTZdIXSMnTM4V agent@fractal"
      ];
    };
    # Hardware
    graphics = {
      enable = true;
      vendors = [ "intel" ];
    };
    # External
    disko.disks = {
      main = {
        device = "/dev/disk/by-id/nvme-CT500P3PSSD8_24234937AA27";
        format = "ext4";
        isBootable = true;
      };
      media = {
        device = "/dev/disk/by-id/nvme-KIOXIA-EXCERIA_PLUS_G3_SSD_XEHKF0CNZ0EA";
        format = "ext4";
        mountpoint = "/mnt/media";
        destroy = false;
      };
    };
    # Services
    caddy = {
      enable = true;
      externalPort = 4433; # Router port forward to 443, TCP and UDP
    };
    crowdsec.enable = true;
    # Containers
    containers.mediaDir = "/mnt/media";
    containers.services = {
      homepage = {
        enable = true;
        hostPort = 8000;
      };
      adguard = {
        enable = true;
        hostPort = 8001;
      };
      ddns-updater = {
        enable = true;
        hostPort = 8002;
      };
      jellyfin = {
        enable = true;
        hostPort = 8003;
      };
      soulsync = {
        enable = true;
        hostPort = 8004;
      };
      servarr = {
        enable = true;
        hostPorts = {
          radarr = 8005;
          sonarr = 8006;
          prowlarr = 8007;
          bazarr = 8010;
        };
      };
      qbittorrent = {
        enable = true;
        hostPort = 8008;
      };
      unmanic = {
        enable = true;
        hostPort = 8009;
      };
      trilium = {
        enable = true;
        hostPort = 8011;
      };
      trawl = {
        enable = true;
        hostPort = 8012;
      };
      sure = {
        enable = true;
        hostPort = 8013;
      };
      sure-worker.enable = true;
      sure-db.enable = true;
      ntfy = {
        enable = true;
        hostPort = 8015;
      };
      slskd = {
        enable = true;
        hostPort = 8016;
      };
      navidrome = {
        enable = true;
        hostPort = 8018;
      };
      cobalt = {
        enable = true;
        hostPort = 8017;
      };
      cobalt-api = {
        enable = true;
        hostPort = 8019;
      };
      vertd.enable = true;
      vert = {
        enable = true;
        hostPort = 8020;
      };
    };
  };

  # Restart 30 s after a panic or a failed initrd, so boot counting can fall back unattended
  boot.kernelParams = [
    "panic=30"
    "boot.panic_on_fail"
  ];
}
