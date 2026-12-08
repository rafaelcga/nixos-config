{ config, ... }:
let
  inherit (config.modules.nixos.containers) dataDir;
in
{
  modules.nixos.containers.services.deemix = {
    uid = 14;
    engine = "oci";
    image = "ghcr.io/bambanah/deemix:latest";
    containerPort = 6595;
    dataDir = "/config";
    excludeFromBackup = [ "downloads/**" ];
    # Leftovers once Aurral has imported
    cleanDirs = [ "downloads" ];
    environment = {
      # Root inside is the host's container user (`ociHostId` = 0)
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
