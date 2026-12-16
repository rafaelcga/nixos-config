# convertx: a self-hosted online file converter (https://github.com/C4illin/ConvertX).
# Local only: reached over plain HTTP on the LAN, no Caddy vhost
{
  flake.modules.nixos.containers = { config, ... }: {
    modules.nixos.containers.services.convertx = {
      uid = 20;
      engine = "oci";
      image = "ghcr.io/c4illin/convertx:latest";
      containerPort = 3000;
      # Its SQLite database; uploads and outputs are transient, auto-deleted after 24 h
      dataDir = "/app/data";
      excludeFromBackup = [
        "uploads/**"
        "output/**"
      ];
      environment = {
        # Root inside is the host's container user (`ociHostId` = 0): its entrypoint
        # drops to that ID, so the files it writes are owned by the container user
        PUID = "0";
        PGID = "0";
        # 022, not 002: every container shares this user, so group-write adds nothing
        UMASK = "022";
        TZ = config.time.timeZone;
        # LAN-only over plain HTTP: else its auth cookie is `Secure` and never sent back
        HTTP_ALLOWED = "true";
      };
    };
  };
}
