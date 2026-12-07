{ config, lib, ... }:
let
  cfg = config.modules.nixos.containers.services.trilium;
  configModules = config.modules.nixos;
in
lib.mkMerge [
  {
    modules.nixos.containers.services.trilium = {
      uid = 9;
      engine = "oci";
      image = "docker.io/triliumnext/trilium:latest";
      containerPort = 8080;
      dataDir = "/home/node/trilium-data";
      environment.TRILIUM_NETWORK_TRUSTEDREVERSEPROXY = "1";
    };
  }
  (lib.mkIf cfg.enable {
    # Runs as the host's container user, so its files are owned by it. USER_UID can't
    # do that rootless: uid 2000 inside maps to a sub-uid, and `usermod -u 0` fails
    virtualisation.oci-containers.containers.trilium.extraOptions = [ "--userns=keep-id" ];

    modules.nixos.caddy = lib.mkIf configModules.caddy.enable {
      virtualHosts.trilium = {
        originHost = cfg.address;
        originPort = cfg.hostPort;
        # Web form, desktop sync, token/web clipper and ETAPI logins
        loginPaths = [
          "/login"
          "/api/login/sync"
          "/api/login/token"
          "/api/sender/login"
          "/etapi/auth/login"
        ];
        extraConfig = ''
          header Content-Security-Policy "default-src 'self' 'unsafe-inline' 'unsafe-eval' data: blob:; script-src 'self' 'unsafe-inline' 'unsafe-eval'; style-src 'self' 'unsafe-inline'; img-src 'self' data: blob: https:; font-src 'self' data:; connect-src 'self' ws: wss: http: https:; worker-src 'self' blob:; frame-src 'self' blob:; frame-ancestors 'self';"
          header -X-Frame-Options
        '';
      };
    };
  })
]
