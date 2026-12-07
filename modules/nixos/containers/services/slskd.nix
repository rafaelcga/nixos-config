{
  config,
  lib,
  userName,
  ...
}:
let
  cfg = config.modules.nixos.containers.services.slskd;
  inherit (config.modules.nixos.containers) user dataDir;
  inherit (config.sops) placeholder;

  envFile = config.sops.templates."slskd/env".path;
  # Fixed by the nixpkgs module (`--app-dir`)
  appDir = "/var/lib/slskd";
  musicDir = "/media/Music";
in
lib.mkMerge [
  {
    modules.nixos.containers.services.slskd = {
      uid = 13;
      containerPort = 5030;
      dataDir = appDir;
      behindVpn = true;
      excludeFromBackup = [
        "downloads/**"
        "incomplete/**"
      ];
      # Shared with the network
      userMounts.${musicDir} = {
        hostPath = "/mnt/media/Music";
        isReadOnly = true;
      };
    };
  }
  (lib.mkIf cfg.enable {
    sops = {
      secrets = lib.genAttrs [
        "slskd/soulseek_username"
        "slskd/soulseek_password"
        # API key, also used by Homepage
        "slskd/slskd"
        "passwords/services"
      ] (_: { });

      templates."slskd/env" = {
        restartUnits = [ "container@slskd.service" ];
        content = ''
          SLSKD_SLSK_USERNAME=${placeholder."slskd/soulseek_username"}
          SLSKD_SLSK_PASSWORD=${placeholder."slskd/soulseek_password"}
          SLSKD_USERNAME=${userName}
          SLSKD_PASSWORD=${placeholder."passwords/services"}
          SLSKD_API_KEY=${placeholder."slskd/slskd"}
        '';
      };
    };

    # Mounted by Aurral before slskd first creates them
    systemd.tmpfiles.settings."11-slskd-downloads" =
      lib.genAttrs
        [
          "${dataDir}/slskd/downloads"
          "${dataDir}/slskd/incomplete"
        ]
        (_: {
          d = {
            user = user.name;
            inherit (user) group;
            mode = "2775";
          };
        });

    containers.slskd = {
      bindMounts.${envFile}.isReadOnly = true;

      config = {
        networking.firewall.allowedTCPPorts = [ cfg.containerPort ];

        services.slskd = {
          enable = true;
          user = user.name;
          inherit (user) group;
          environmentFile = envFile;
          openFirewall = true;

          settings = {
            web.port = cfg.containerPort;
            directories = {
              downloads = "${appDir}/downloads";
              incomplete = "${appDir}/incomplete";
            };
            shares.directories = [ musicDir ];
          };
        };
      };
    };
  })
]
