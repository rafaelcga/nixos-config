# vert: a self-hosted file converter (https://github.com/VERT-sh/VERT): its frontend,
# which proxies /api to vertd, and vertd, which converts videos on the GPU (VA-API).
# LAN-only: HTTPS through a local Caddy vhost, or plain HTTP on its host port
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

      # vertd on the page's own origin: works over the Caddy vhost and the host port alike
      web = "${
        pkgs.local.vert-web.override {
          vertdUrl = "/";
        }
      }/share/vert-web";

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
            caddy.vert = {
              isLocal = true;
              # Caddy's default, loosened only where it breaks: SvelteKit's inline bootstrap
              # and Svelte's inline styles, wasm-vips' eval, wasm workers and previews from blob:
              extraConfig = ''
                header Content-Security-Policy "default-src 'self'; script-src 'self' 'unsafe-inline' 'unsafe-eval'; style-src 'self' 'unsafe-inline'; img-src 'self' data: blob:; font-src 'self'; connect-src 'self'; media-src 'self' blob:; object-src 'none'; child-src 'self'; frame-src 'self'; worker-src 'self' blob:; frame-ancestors 'none'; form-action 'self'; base-uri 'self'; upgrade-insecure-requests; block-all-mixed-content;"
              '';
            };
          };

          vertd = {
            uid = 21;
            containerPort = 24153;
            memoryLimit = 4;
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
          services.caddy = {
            enable = true;
            # TLS is the host Caddy's
            globalConfig = "auto_https off";
            virtualHosts.":${toString cfg.containerPort}".extraConfig = ''
              # Isolated on first load (SharedArrayBuffer for the multithreaded wasm engines),
              # rather than after its service worker adds these and reloads
              header Cross-Origin-Opener-Policy same-origin
              header Cross-Origin-Embedder-Policy credentialless

              handle /api/* {
                reverse_proxy ${vertd.address}:${toString vertd.containerPort}
              }
              handle {
                root * ${web}
                # Client-side routes, as upstream's nginx/default.conf
                try_files {path} {path}/index.html /index.html
                file_server
              }
            '';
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
