{
  modules.nixos = {
    # System
    networking = {
      staticIp = "192.168.1.2";
      defaultInterface = "enp1s0";
    };
    upgrade.enable = true;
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
      externalPort = 4433; # Router port forward to 443
    };
    crowdsec.enable = true;
    # Containers
    containers.services = {
      homepage = {
        enable = true;
        hostPort = 8000;
        userMounts."/media" = {
          hostPath = "/mnt/media";
          isReadOnly = true;
        };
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
        userMounts."/media" = {
          hostPath = "/mnt/media";
          isReadOnly = true;
        };
      };
      aurral = {
        enable = true;
        hostPort = 8004; # Formerly Lidarr's
      };
      servarr = {
        enable = true;
        hostPorts = {
          radarr = 8005;
          sonarr = 8006;
          prowlarr = 8007;
          bazarr = 8010;
        };
        userMounts."/media" = {
          hostPath = "/mnt/media";
          isReadOnly = false;
        };
      };
      qbittorrent = {
        enable = true;
        hostPort = 8008;
      };
      unmanic = {
        enable = true;
        hostPort = 8009;
        userMounts."/media" = {
          hostPath = "/mnt/media";
          isReadOnly = false;
        };
      };
      trilium = {
        enable = true;
        hostPort = 8011;
      };
      trawl = {
        enable = true;
        hostPort = 8012;
      };
      firefly-iii = {
        enable = true;
        hostPort = 8013;
        hostPorts.firefly-iii-importer = 8014;
      };
      ntfy = {
        enable = true;
        hostPort = 8015;
      };
      slskd = {
        enable = true;
        hostPort = 8016;
      };
      tidarr = {
        enable = true;
        hostPort = 8017;
      };
      navidrome = {
        enable = true;
        hostPort = 8018;
      };
    };
  };
}
