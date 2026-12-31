# Hosts evaluate nothing: they download the system CI built for them (.github/workflows/build-flake.yml)
{
  flake.modules.nixos.upgrade =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      cfg = config.modules.nixos.upgrade;
      inherit (config.networking) hostName;

      repo = "rafaelcga/nixos-config";
      manifest = "https://github.com/${repo}/releases/download/systems/systems.json";

      # `main` as of its last successful CI build
      flake = "github:${repo}/deployed";
      # Workaround: iets (as of 0e8784f) only evaluates local flakes, and plain Nix is ~9x slower.
      # REVIEW when iets updates: if `nix build --no-link --refresh ${flake}#<attr>` no longer
      # prints "iets: falling back to nix", drop this and use `nh os switch --refresh ${flake}`.
      # --refresh is needed either way: Nix caches the branch's commit for an hour
      localFlake = ''"path:$(nix flake prefetch --refresh --json ${flake} | ${lib.getExe pkgs.jq} -r .storePath)"'';

      # What the last upgrade since boot asks of the user, for their session to show
      notice = "/run/nixos-upgrade-notice";
      hasDesktop = config.services.graphical-desktop.enable;

      upgrade = pkgs.writeShellApplication {
        name = "nixos-upgrade";
        runtimeInputs = [
          config.nix.package
          config.system.build.nixos-rebuild
          config.systemd.package
          pkgs.coreutils
          pkgs.curl
          pkgs.gitMinimal
          pkgs.jq
        ];
        text = ''
          profile=/nix/var/nix/profiles/system
          # In /run, so gone after a reboot: a generation that failed to boot can't cause a loop
          reboot_needed=/run/nixos-upgrade-reboot

          # Up to 10 min for a laptop to get online
          manifest=$(curl -fsSL --max-time 30 --retry 20 --retry-delay 30 --retry-all-errors ${manifest})
          get() { jq -er "$1" <<<"$manifest"; }
          system=$(get '.systems["${hostName}"]')
          published=$(get .published)
          rev=$(get .rev)
          switched=$(stat -c %Y "$profile")

          status=0
          if [[ $system == "$(readlink -f "$profile")" ]]; then
            echo "Already on the deployed system"
          elif ((published <= switched)); then
            # Switched or rolled back by hand since: kept until the next deployment
            echo "The current generation is newer than the deployment, keeping it"
          else
            # A new system may come from caches this one doesn't know yet
            NIX_CONFIG=$(get .nixConfig)
            export NIX_CONFIG
            # Built from source only if a cache dropped part of it, and not if it only lacked it before
            # `nix-store` as iets, behind `nix`, can't even start with 2 GB of RAM
            nix-store --realise --option narinfo-cache-negative-ttl 0 "$system" ||
              nix build --no-link "github:${repo}/$rev#nixosConfigurations.${hostName}.config.system.build.toplevel"
            if (($(stat -c %Y "$profile") != switched)); then
              echo "Switched by hand during the download, keeping that"
              exit 0
            fi
            nixos-rebuild boot --store-path "$system"

            # A new kernel or driver waits for a reboot: the new userspace may not work with the old
            kernel() { readlink "$1"/{initrd,kernel,kernel-modules}; }
            if [[ $(kernel /run/booted-system) == "$(kernel "$system")" ]]; then
              nixos-rebuild switch --store-path "$system" || status=$?
            fi
            # Some changes can't be made live either, and a unit that fails to restart isn't one
            if [[ $(readlink -f /run/current-system) == "$system" ]]; then
              echo "The update is active. Restart if something doesn't work as it should." >${notice}
            else
              echo "The upgrade needs a reboot"
              touch "$reboot_needed"
              echo "Restart to finish the update." >${notice}
            fi
          fi
          ${lib.optionalString cfg.reboot ''
            hour=$(date +%-H)
            if [[ -e $reboot_needed ]] && ((hour >= 4 && hour < 6)); then
              shutdown -r +1
            fi
          ''}
          exit "$status"
        '';
      };
    in
    {
      options.modules.nixos.upgrade = {
        enable = lib.mkEnableOption "upgrades to the last deployed system, after boot and nightly" // {
          default = true;
        };

        reboot = lib.mkEnableOption "reboots between 04:00 and 06:00 if an upgrade needs one";
      };

      config = lib.mkMerge [
        {
          # Manual upgrades, without a checkout
          environment.shellAliases = {
            nh-switch = "nh os switch ${localFlake}";
            nh-boot = "nh os boot ${localFlake}";
          };
        }
        (lib.mkIf cfg.enable {
          modules.nixos = {
            notify.onFailure = [ "nixos-upgrade" ];
            scheduler.background.services = [ "nixos-upgrade" ];
          };

          systemd = {
            services.nixos-upgrade = {
              description = "Upgrade to the last deployed system";
              after = [ "network-online.target" ];
              wants = [ "network-online.target" ];
              # It runs the switch that would restart it
              restartIfChanged = false;
              unitConfig.X-StopOnRemoval = false;
              environment = config.nix.envVars // {
                HOME = "/root";
              };
              serviceConfig = {
                Type = "oneshot";
                ExecStart = lib.getExe upgrade;
              };
            };

            timers.nixos-upgrade = {
              description = "Upgrades after boot and nightly";
              wantedBy = [ "timers.target" ];
              timerConfig = {
                OnBootSec = "1min";
                OnCalendar = "04:00"; # In the reboot window
              };
            };
          };
        })
        # From the user's session: root can't reach it, and it may start after the upgrade
        (lib.mkIf (cfg.enable && hasDesktop) {
          systemd.user = {
            services.nixos-upgrade-notify = {
              description = "Notify of a finished upgrade";
              wantedBy = [ "graphical-session.target" ];
              after = [ "graphical-session.target" ];
              unitConfig = {
                ConditionPathExists = notice;
                StartLimitIntervalSec = 120;
                StartLimitBurst = 20;
              };
              serviceConfig = {
                Type = "oneshot";
                # The notification daemon may still be starting
                Restart = "on-failure";
                RestartSec = 3;
              };
              script = ''
                ${lib.getExe pkgs.libnotify} -u critical -t 0 -a "System update" -i system-software-update \
                  "System updated" "$(<${notice})"
              '';
            };

            paths.nixos-upgrade-notify = {
              description = "Watch for finished upgrades";
              wantedBy = [ "graphical-session.target" ];
              partOf = [ "graphical-session.target" ];
              pathConfig.PathChanged = notice;
            };
          };
        })
      ];
    };
}
