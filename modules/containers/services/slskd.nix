{
  flake.modules.nixos.containers =
    {
      config,
      lib,
      ...
    }:
    let
      userName = config.modules.nixos.user.name;
      cfg = config.modules.nixos.containers.services.slskd;
      inherit (config.modules.nixos.containers) user mediaDir;
      inherit (config.sops) placeholder;

      envFile = config.sops.templates."slskd/env".path;
      # Fixed by the nixpkgs module (`--app-dir`)
      appDir = "/var/lib/slskd";
      musicDir = "/media/Music";
    in
    lib.mkMerge [
      {
        modules.nixos.containers.vpns.slskd = {
          uid = 19;
          portForwarding = true;
        };

        modules.nixos.containers.services.slskd = {
          uid = 13;
          containerPort = 5030;
          dataDir = appDir;
          vpn = "slskd";
          # Picked up at start (see `package`)
          forwardedPort.restartUnits = [ "slskd.service" ];
          excludeFromBackup = [
            "downloads/**"
            "incomplete/**"
            "logs/**"
          ];
          # Leftovers once SoulSync has imported, and stalled transfers
          cleanDirs = [
            "downloads"
            "incomplete"
          ];
          # Shared with the network
          userMounts.${musicDir} = {
            hostPath = "${mediaDir}/Music";
            isReadOnly = true;
          };
          secrets = lib.genAttrs [
            "slskd/soulseek_username"
            "slskd/soulseek_password"
            # API key, also used by Homepage
            "slskd/slskd"
            "passwords/services"
          ] (_: { });
          templates."slskd/env" = {
            content = ''
              SLSKD_SLSK_USERNAME=${placeholder."slskd/soulseek_username"}
              SLSKD_SLSK_PASSWORD=${placeholder."slskd/soulseek_password"}
              SLSKD_USERNAME=${userName}
              SLSKD_PASSWORD=${placeholder."passwords/services"}
              SLSKD_API_KEY=${placeholder."slskd/slskd"}
            '';
          };
        };
      }
      (lib.mkIf cfg.enable {
        containers.slskd = {
          config =
            { pkgs, ... }:
            {
              services.slskd = {
                enable = true;
                inherit (user) user group;
                environmentFile = envFile;

                # Listens on the VPN's forwarded port; the environment can't override slskd.yml
                package = pkgs.writeShellScriptBin "slskd" ''
                  args=()
                  if [[ -r ${cfg.forwardedPort.file} ]]; then
                    args+=(--slsk-listen-port "$(< ${cfg.forwardedPort.file})")
                  fi
                  exec ${pkgs.slskd}/bin/slskd "$@" "''${args[@]}"
                '';

                settings = {
                  web.port = cfg.containerPort;
                  # `downloads` and `incomplete` left to their defaults: set, they'd become
                  # ReadWritePaths, which fail the unit if missing
                  shares = {
                    directories = [ musicDir ];
                    # Minutes; by default it never rescans, so new music isn't shared
                    cache.retention = 360;
                  };
                };
              };
            };
        };
      })
    ];
}
