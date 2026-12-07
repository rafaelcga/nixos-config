{ config, lib, ... }:
let
  cfg_containers = config.modules.nixos.containers.services;
  cfg = cfg_containers.servarr;
  inherit (config.modules.nixos.containers) user dataDir mediaDir;

  servarrServices = [
    "radarr"
    "sonarr"
    "prowlarr"
  ];
in
lib.mkMerge [
  {
    modules.nixos.containers.services.servarr = {
      uid = 7;
      containerPorts = {
        radarr = 7878;
        sonarr = 8989;
        prowlarr = 9696;
        bazarr = 6767;
      };
      dataDir = "/var/lib/servarr";
      behindVpn = true;
      # Recreated by the apps: logs and artwork (re-downloaded on the next refresh)
      excludeFromBackup = [
        "*/logs/**"
        "*/logs.db*"
        "*/MediaCover/**"
        "bazarr/log/**"
      ];

      userMounts = lib.mkMerge [
        {
          "/media" = {
            hostPath = mediaDir;
            isReadOnly = false;
          };
        }
        (lib.mkIf cfg_containers.qbittorrent.enable {
          "${cfg_containers.qbittorrent.dataDir}/downloads" = {
            hostPath = "${dataDir}/qbittorrent/downloads";
            isReadOnly = false;
          };
        })
      ];
    };
  }
  (lib.mkIf cfg.enable {
    sops = {
      # Restart the consumer when a rotated secret changes
      templates."servarr-env".restartUnits = [ "container@servarr.service" ];
      secrets =
        let
          mkSecret = service: lib.nameValuePair "servarr/${service}" { };
        in
        lib.genAttrs' servarrServices mkSecret;

      templates."servarr-env".content =
        let
          mkApiKey =
            service:
            let
              apiKey = config.sops.placeholder."servarr/${service}";
            in
            "${lib.toUpper service}__AUTH__APIKEY=${apiKey}";
        in
        lib.concatMapStringsSep "\n" mkApiKey servarrServices;
    };

    containers.servarr = {
      bindMounts = {
        "${config.sops.templates."servarr-env".path}" = {
          isReadOnly = true;
        };
      };

      config = {
        services = lib.mkMerge [
          (
            let
              mkService =
                name:
                {
                  enable = true;
                  dataDir = "${cfg.dataDir}/${name}";
                  settings.server.port = cfg.containerPorts.${name};
                  environmentFiles = [ config.sops.templates."servarr-env".path ];
                  openFirewall = true;
                }
                // lib.optionalAttrs (name != "prowlarr") {
                  inherit (user) user group;
                };
            in
            lib.genAttrs servarrServices mkService
          )
          {
            bazarr = {
              enable = true;
              dataDir = "${cfg.dataDir}/bazarr";
              settings.general.port = cfg.containerPorts.bazarr;
              openFirewall = true;
              inherit (user) user group;
            };
          }
        ];
      };
    };
  })
]
