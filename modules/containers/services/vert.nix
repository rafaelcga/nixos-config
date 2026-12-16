# vert: a self-hosted file converter (https://github.com/VERT-sh/VERT): its frontend
# (built to bake in our vertd) and vertd, which converts videos on the GPU (VA-API).
# LAN-only over plain HTTP, no Caddy vhost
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
      cfg = cfg_containers.vert;
      vertd = cfg_containers.vertd;
      inherit (config.modules.nixos.containers) user;
      inherit (config.modules.nixos.networking) staticIp;

      # What clients reach: the browser uploads files to vertd directly
      vertdUrl =
        if staticIp != null && vertd.hostPort != null then
          "http://${staticIp}:${toString vertd.hostPort}"
        else
          vertd.url;

      web = "${pkgs.local.vert-web.override { inherit vertdUrl; }}/share/vert-web";

      # VA-API vendor, forced: a failed wgpu (Vulkan) detection would silently fall back to the CPU
      vaapiVendor = lib.findFirst (
        vendor:
        lib.elem vendor [
          "intel"
          "amd"
        ]
      ) null config.modules.nixos.graphics.vendors;
    in
    lib.mkMerge [
      {
        modules.nixos.containers.services = {
          vert = {
            uid = 20;
            containerPort = 8787;
            enableBackup = false;
          };

          vertd = {
            uid = 21;
            containerPort = 24153;
            # Stateless: input and output are transient, wiped at start
            enableBackup = false;
            gpuPassthrough = lib.mkDefault true;
          };
        };
      }
      (lib.mkIf cfg.enable {
        assertions = [
          {
            assertion = vertd.enable;
            message = "The VERT frontend needs its conversion backend: enable `containers.services.vertd`";
          }
        ];

        containers.vert.config = {
          services.static-web-server = {
            enable = true;
            listen = "[::]:${toString cfg.containerPort}";
            root = web;
            # Client-side routes, as upstream's nginx/default.conf
            configuration.general.page-fallback = "${web}/index.html";
          };
        };
      })
      (lib.mkIf vertd.enable {
        # Conversions yield the CPU to the other containers, as unmanic's
        systemd.services.${vertd.serviceName}.serviceConfig.CPUWeight = 20;

        containers.vertd.config =
          { config, ... }:
          {
            systemd.services.vertd = {
              wantedBy = [ "multi-user.target" ];
              environment = {
                PORT = toString vertd.containerPort;
                # Retry failed GPU conversions (codec or driver limits) on the CPU
                ALLOW_CPU_FALLBACK = "true";
                VERTD_FORCE_GPU = lib.mkIf (vertd.gpuPassthrough && vaapiVendor != null) vaapiVendor;
                LIBVA_DRIVER_NAME = config.environment.sessionVariables.LIBVA_DRIVER_NAME or null;
              };
              serviceConfig = {
                ExecStart = lib.getExe pkgs.local.vertd;
                User = user.name;
                Group = user.group;
                # Inherited by its ffmpeg workers
                Nice = 10;
                Restart = "always";
                RestartSec = 10;

                # Writes input/, output/ and permanent/ to its working directory
                CacheDirectory = "vertd";
                WorkingDirectory = "/var/cache/vertd";

                CapabilityBoundingSet = [ "" ];
                NoNewPrivileges = true;
                ProtectSystem = "strict";
                ProtectHome = true;
                ProtectClock = true;
                ProtectHostname = true;
                LockPersonality = true;
                RestrictRealtime = true;
                RestrictSUIDSGID = true;
                RestrictAddressFamilies = [
                  "AF_UNIX"
                  "AF_INET"
                  "AF_INET6"
                ];
                SystemCallArchitectures = "native";
                SystemCallFilter = [
                  "@system-service"
                  "~@privileged"
                ];
              };
            };
          };
      })
    ];
}
