{
  flake.modules.nixos.containers =
    { config, lib, ... }:
    let
      cfg = config.modules.nixos.containers.services.ddns-updater;

      configPath = config.sops.templates."ddns-updater/config.json".path;
      credentialName = "config.json";
    in
    lib.mkMerge [
      {
        modules.nixos.containers.services.ddns-updater = {
          uid = 3;
          containerPort = 8000;
          secrets = lib.genAttrs [ "porkbun/api_key" "porkbun/api_secret_key" ] (_: { });
          # https://github.com/qdm12/ddns-updater/blob/master/docs/porkbun.md
          # A credential, so the shared container UID can't read the Porkbun keys
          templates."ddns-updater/config.json" = {
            content = ''
              {
                "settings": [
                  {
                    "provider": "porkbun",
                    "domain": "*.${config.sops.placeholder."web_domain"}",
                    "api_key": "${config.sops.placeholder."porkbun/api_key"}",
                    "secret_api_key": "${config.sops.placeholder."porkbun/api_secret_key"}"
                  }
                ]
              }
            '';
          };
        };
      }
      (lib.mkIf cfg.enable {
        containers.ddns-updater = {
          config = {
            services.ddns-updater = {
              enable = true;
              environment = {
                # %d: the unit's credentials directory
                CONFIG_FILEPATH = "%d/${credentialName}";
                PERIOD = "5m";
                HTTP_TIMEOUT = "10s";
                LISTENING_ADDRESS = ":${toString cfg.containerPort}";
                RESOLVER_ADDRESS = "9.9.9.9:53";
                TZ = config.time.timeZone;
              };
            };

            # Upstream uses DynamicUser: only root (mapped to the secret's owner) can read it
            systemd.services.ddns-updater.serviceConfig.LoadCredential = [
              "${credentialName}:${configPath}"
            ];
          };
        };
      })
    ];
}
