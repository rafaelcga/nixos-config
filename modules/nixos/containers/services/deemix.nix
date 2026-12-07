{ config, lib, ... }:
let
  cfg = config.modules.nixos.containers.services.deemix;
  inherit (config.modules.nixos.containers) user dataDir;
in
lib.mkMerge [
  {
    modules.nixos.containers.services.deemix = {
      uid = 14;
      engine = "oci";
      image = "ghcr.io/bambanah/deemix:latest";
      containerPort = 6595;
      dataDir = "/config";
      excludeFromBackup = [ "downloads/**" ];
      environment = {
        # Rootless podman: root inside is the container user on the host
        PUID = "0";
        PGID = "0";
        UMASK_SET = "002";
      };
      # Mounted at the same path in Aurral
      userMounts."/downloads" = {
        hostPath = "${dataDir}/deemix/downloads";
        isReadOnly = false;
      };
    };
  }
  (lib.mkIf cfg.enable {
    # Must exist before the mount
    systemd.tmpfiles.settings."11-deemix-downloads"."${dataDir}/deemix/downloads".d = {
      user = user.name;
      inherit (user) group;
      mode = "2775";
    };
  })
]
