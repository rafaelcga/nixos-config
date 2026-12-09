{ config, lib, ... }:
let
  cfg = config.modules.nixos.containers.services.tidarr;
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
        ".processing/**"
        "nzb_downloads/**"
      ];
      # Leftovers once Aurral has imported
      cleanDirs = [ "nzb_downloads" ];
      environment = {
        # Root inside is the host's container user (`ociHostId` = 0)
        PUID = "0";
        PGID = "0";
        UMASK = "0002";
      };
      environmentFiles = [ config.sops.templates."tidarr/env".path ];
    };
  }
  (lib.mkIf cfg.enable {
    sops = {
      secrets."passwords/services" = { };
      # Web UI login; Aurral uses the API key instead
      templates."tidarr/env" = {
        restartUnits = [ cfg.unitName ];
        content = ''
          ADMIN_PASSWORD=${config.sops.placeholder."passwords/services"}
        '';
      };
    };
  })
]
