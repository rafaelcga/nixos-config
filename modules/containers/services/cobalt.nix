# cobalt media downloader: the API (official image) and its web frontend (built
# from source, pointed at the API's LAN port). Processing (merging, converting) runs
# on the API by default, at low priority; over plain HTTP the browser could only do
# it single-threaded and in memory
{
  flake.modules.nixos.containers =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      cfg_containers = config.modules.nixos.containers.services;
      cfg = cfg_containers.cobalt;
      api = cfg_containers.cobalt-api;
      inherit (config.modules.nixos.networking) staticIp;

      # What clients reach: download (tunnel) links and the frontend's requests
      apiUrl =
        if staticIp != null && api.hostPort != null then
          "http://${staticIp}:${toString api.hostPort}/"
        else
          "${api.url}/";

      web = "${
        pkgs.local.cobalt-web.override {
          defaultApi = apiUrl;
          localProcessing = false;
        }
      }/share/cobalt-web";
    in
    lib.mkMerge [
      {
        modules.nixos.containers.services = {
          cobalt = {
            uid = 17;
            containerPort = 8787;
            enableBackup = false;
          };

          cobalt-api = {
            uid = 18;
            engine = "oci";
            image = "ghcr.io/imputnet/cobalt:latest";
            containerPort = 9000;
            # Stateless
            enableBackup = false;
            environment = {
              API_URL = apiUrl;
              # ffmpeg's nice value: yields the CPU to the other services
              PROCESSING_PRIORITY = "10";
            };
            extraOptions = [
              "--read-only"
              "--init"
            ];
          };
        };
      }
      (lib.mkIf cfg.enable {
        assertions = [
          {
            assertion = api.enable;
            message = "The cobalt frontend needs its API: enable `containers.services.cobalt-api`";
          }
        ];

        containers.cobalt.config = {
          services.static-web-server = {
            enable = true;
            listen = "[::]:${toString cfg.containerPort}";
            root = web;
            # Client-side routes
            configuration.general.page-fallback = "${web}/404.html";
          };
        };
      })
    ];
}
