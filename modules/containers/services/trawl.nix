{
  flake.modules.nixos.containers = {
    modules.nixos.containers.services.trawl = {
      uid = 10;
      engine = "oci";
      image = "ghcr.io/germondai/trawl:latest";
      containerPort = 8191;
      memoryLimit = 4;
      dataDir = "/data/metrics";
      vpn = "mask";
      enableBackup = false;
      environment = {
        SESSION_CACHE_DRIVER = "memory";
        METRICS_DASHBOARD_ENABLED = "true";
        BROWSER_MAX_CONTENT_PROCESSES = "4";
      };
      extraOptions = [ "--shm-size=1g" ];
    };
  };
}
