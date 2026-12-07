{ config, lib, ... }:
let
  cfg = config.modules.nixos.containers.services.tidarr;
  inherit (config.modules.nixos.containers) user dataDir;

  envFile = config.sops.templates."tidarr/env".path;
in
lib.mkMerge [
  {
    modules.nixos.containers.services.tidarr = {
      uid = 14;
      engine = "oci";
      image = "docker.io/cstaelen/tidarr:latest";
      containerPort = 8484;
      dataDir = "/shared";
      excludeFromBackup = [
        "nzb_downloads/**"
        ".processing/**"
      ];
      environment = {
        # Rootless podman: root inside is the container user on the host
        PUID = "0";
        PGID = "0";
        UMASK = "0002";
      };
      # Direct downloads from its own UI; Aurral's go to `nzb_downloads`
      userMounts."/music" = {
        hostPath = "/mnt/media/Music";
        isReadOnly = false;
      };
    };
  }
  (lib.mkIf cfg.enable {
    sops = {
      secrets."passwords/services" = { };
      templates."tidarr/env" = {
        owner = user.name;
        restartUnits = [ "podman-tidarr.service" ];
        content = ''
          ADMIN_PASSWORD=${config.sops.placeholder."passwords/services"}
        '';
      };
    };

    # Mounted by Aurral before Tidarr first creates it
    systemd.tmpfiles.settings."11-tidarr-downloads"."${dataDir}/tidarr/nzb_downloads".d = {
      user = user.name;
      inherit (user) group;
      mode = "2775";
    };

    virtualisation.oci-containers.containers.tidarr.environmentFiles = [ envFile ];
  })
]
