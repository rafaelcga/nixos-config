{ config, ... }:
{
  modules.nixos.containers.services.trilium = {
    uid = 9;
    engine = "oci";
    image = "docker.io/triliumnext/trilium:latest";
    # Runs as the host's container user (uid 2000 inside), so its files are owned by it
    ociHostId = config.modules.nixos.containers.user.uid;
    containerPort = 8080;
    dataDir = "/home/node/trilium-data";
    environment.TRILIUM_NETWORK_TRUSTEDREVERSEPROXY = "1";
    caddy.trilium = {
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
}
