{
  flake.modules.nixos.containers =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      cfg = config.modules.nixos.containers;

      split = lib.partition (name: cfg.services.${name}.enable && cfg.services.${name}.enableBackup) (
        lib.attrNames cfg.services
      );
      backedUp = split.right;
      notBackedUp = split.wrong;

      # restic patterns, anchored to `cfg.dataDir`
      excludesFile =
        let
          inDataDir = path: "${cfg.dataDir}/${lib.removePrefix "/" path}";
          perContainerExcludes = lib.concatMap (
            name:
            map (path: inDataDir "${name}/${lib.removePrefix "/" path}") cfg.services.${name}.excludeFromBackup
          ) backedUp;
          allExcludes = [
            (inDataDir ".container-home") # Leftover rootless podman storage (safe to delete)
          ]
          ++ map inDataDir cfg.backup.extraExcludes
          ++ perContainerExcludes
          ++ map inDataDir notBackedUp;
        in
        pkgs.writeText "restic-container-excludes" (lib.concatStringsSep "\n" allExcludes + "\n");

      # Only those with a dataDir: stopping a VPN container would take down every one bound to it
      unitsToStop = map (name: cfg.services.${name}.unitName) (
        lib.filter (
          name: cfg.services.${name}.dataDir != null && cfg.services.${name}.stopDuringBackup
        ) backedUp
      );

      unit = "containers-backup";
      # rclone saves refreshed Proton tokens: it needs a mutable copy of the secret
      rcloneStateDir = "/var/lib/rclone-proton";
      rcloneSecret = config.sops.secrets."rclone_proton_config".path;

      resticEnv = {
        RESTIC_REPOSITORY = "rclone:${cfg.backup.remotePath}";
        RESTIC_PASSWORD_FILE = config.sops.secrets."restic/password".path;
        RESTIC_CACHE_DIR = "/var/cache/${unit}";
        RCLONE_CONFIG = "${rcloneStateDir}/rclone.conf";
      };
      exportResticEnv = ''
        ${lib.toShellVars resticEnv}
        export ${lib.concatStringsSep " " (lib.attrNames resticEnv)}
      '';
    in
    {
      config = lib.mkIf (cfg.backup.enable && backedUp != [ ]) {
        modules.nixos.notify.onFailure = [ unit ];

        sops.secrets = {
          "rclone_proton_config" = { };
          # Losing it makes the backups unreadable: keep a copy outside this machine
          "restic/password" = { };
        };

        # `restic-containers snapshots`, `restic-containers restore latest --target /tmp/r`, etc.
        environment.systemPackages = [
          (pkgs.writeShellApplication {
            name = "restic-containers";
            runtimeInputs = [
              pkgs.restic
              pkgs.rclone
            ];
            text = ''
              ${exportResticEnv}
              exec restic "$@"
            '';
          })
        ];

        systemd.services.${unit} = {
          description = "Back up ${cfg.dataDir} to Proton Drive with restic";
          wants = [ "network-online.target" ];
          # A catch-up run at boot must not race sops-nix nor the containers' start jobs
          after = [
            "network-online.target"
            "multi-user.target"
          ]
          ++ lib.optional config.sops.useSystemdActivation "sops-install-secrets.service";
          restartIfChanged = false;
          stopIfChanged = false;
          environment = resticEnv;
          serviceConfig = {
            Type = "oneshot";
            TimeoutStopSec = "5min"; # When interrupted, it starts the containers again
            StateDirectory = baseNameOf rcloneStateDir;
            StateDirectoryMode = "0700";
            CacheDirectory = unit;
            CacheDirectoryMode = "0700";
            ExecStart = lib.getExe (
              pkgs.writeShellApplication {
                name = unit;
                runtimeInputs = [
                  pkgs.coreutils
                  pkgs.rclone
                  pkgs.restic
                  config.systemd.package
                ];
                text = ''
                  # Re-seed only when the secret changes, keeping refreshed tokens otherwise
                  seed_hash="${rcloneStateDir}/seed.sha256"
                  secret_hash="$(sha256sum <"${rcloneSecret}" | cut -d' ' -f1)"
                  if [[ ! -f "$RCLONE_CONFIG" || "$(cat "$seed_hash" 2>/dev/null)" != "$secret_hash" ]]; then
                    echo "Seeding rclone.conf from the sops-nix secret..."
                    install -m 600 "${rcloneSecret}" "$RCLONE_CONFIG"
                    echo "$secret_hash" >"$seed_hash"
                  fi

                  # Exit code 10: no repository yet. Anything else (e.g. network) is fatal
                  restic cat config >/dev/null || {
                    rc=$?
                    ((rc == 10)) || exit "$rc"
                    echo "Initializing the restic repository at $RESTIC_REPOSITORY..."
                    restic init
                  }
                  # Left by an interrupted run: `forget` would fail on it every night. Only removes stale ones
                  restic unlock

                  # Stop running containers for a consistent copy; restart them even if it fails
                  stopped=()
                  for unit in ${lib.escapeShellArgs unitsToStop}; do
                    if systemctl is-active --quiet "$unit"; then
                      stopped+=("$unit")
                    fi
                  done
                  restart() {
                    if ((''${#stopped[@]})); then
                      echo "Restarting ''${stopped[*]}"
                      systemctl start "''${stopped[@]}"
                      stopped=()
                    fi
                  }
                  trap restart EXIT
                  if ((''${#stopped[@]})); then
                    echo "Stopping ''${stopped[*]} for the backup..."
                    systemctl stop "''${stopped[@]}"
                  fi

                  restic backup "${cfg.dataDir}" \
                    --exclude-file "${excludesFile}" \
                    --exclude-caches \
                    --verbose
                  # Pruning and checking don't touch dataDir: no need to keep them down
                  restart

                  restic forget --prune ${lib.escapeShellArgs cfg.backup.forgetArgs}
                  # Also downloads and verifies a random part of the data, not only the metadata
                  restic check --read-data-subset=5%
                '';
              }
            );
          };
        };

        systemd.timers.${unit} = {
          description = "Periodic backup timer for NixOS containers";
          wantedBy = [ "timers.target" ];
          timerConfig = {
            # Before the auto-upgrade reboot window (04:00-06:00)
            OnCalendar = "*-*-* 02:00:00";
            RandomizedDelaySec = "30m";
            Persistent = true;
          };
        };
      };
    };
}
