{
  flake.modules.nixos.tor-browser =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      cfg = config.modules.nixos.tor-browser;

      # Only to install from: the VMs then update themselves. Signature checked against
      # 916B8D99C38EAF5E8ADC7A2A8D66066A2EEACCDA (https://www.whonix.org/keys/derivative.asc)
      version = "18.2.4.3";
      size = "1958054640";
      sha256 = "fd0a64f5b25ec4caf8eb205f6b824668a2741c21dd91f53a26851a20fa5b83e9";

      # "Safer", with only what the UI itself sets (kSecuritySettings in SecurityLevel.sys.mjs,
      # 16.0.4): the level alone leaves a new profile's JIT on until a restart
      userJs = lib.concatStrings (
        lib.mapAttrsToList (name: value: "user_pref(\"${name}\", ${builtins.toJSON value});\n") {
          "browser.security_level.security_slider" = 2;
          "javascript.options.ion" = false;
          "javascript.options.baselinejit" = false;
          "javascript.options.native_regexp" = false;
          "javascript.options.asmjs" = false;
          "javascript.options.wasm" = true;
          "mathml.disabled" = true;
          "gfx.font_rendering.graphite.enabled" = false;
          "gfx.font_rendering.opentype_svg.enabled" = false;
          "svg.disabled" = false;
          # Straight to the host: anything else in the VM is lost
          "browser.download.folderList" = 2;
          "browser.download.dir" = "/mnt/shared";
        }
      );

      # What a VM gets at boot, as systemd credentials: no need to modify its image. None needs its
      # desktop, which would also ignore our shutdown request
      credentials =
        units:
        lib.concatMapAttrsStringSep " "
          (
            name: text:
            "-smbios type=11,path=${pkgs.writeText "whonix-credential" "io.systemd.credential:${name}=${text}"}"
          )
          (
            {
              "systemd.unit-dropin.display-manager.service" = "[Unit]\nConditionPathExists=/nonexistent\n";
            }
            // units
          );
      # Runs a service, with the given files, then turns the VM off
      run =
        files: service:
        credentials {
          "tmpfiles.extra" = lib.concatMapAttrsStringSep "" (
            path: text:
            "f+ ${path} 0755 root root - ${lib.replaceStrings [ "\\" "\n" "%" ] [ "\\\\" "\\n" "%%" ] text}\n"
          ) files;
          "systemd.unit-dropin.multi-user.target" = "[Unit]\nWants=run.service\n";
          "systemd.extra-unit.run.service" = ''
            [Unit]
            After=network.target systemd-user-sessions.service mnt-shared-kvm.service
            SuccessAction=poweroff
            FailureAction=poweroff
            [Service]
            ${service}
          '';
        };
      update =
        commands:
        run {
          # Instead of the first start's wizard
          "/usr/local/etc/torrc.d/40_tor_control_panel.conf" = "DisableNetwork 0\n";
          # Outside Qubes, `update-torbrowser --postinst` does nothing without tb_updater_run
          "/etc/torbrowser.d/50_user.conf" = "tb_updater_run=true\n";
          "/etc/default/grub.d/99_no_menu.cfg" = "GRUB_TIMEOUT=0\n";
          "/run/update" = ''
            #!/bin/bash
            set -e
            export DEBIAN_FRONTEND=noninteractive
            # Fails until Tor is connected
            until apt-get --error-on=any update; do sleep 5; done
            apt-get -y --autoremove -o Dpkg::Options::=--force-confold full-upgrade
            ${commands}
            apt-get clean
            update-grub
            fstrim /
            echo updated >/dev/ttyS0
          '';
        } "Type=oneshot\nTimeoutStartSec=40min\nExecStart=/run/update";

      gatewayUpdate = update "";
      workstationUpdate = update "apt-get -y install waypipe\nupdate-torbrowser --postinst --only-if-newer";
      # Only the browser's window leaves the VM, so it's drawn as a native one
      port = "1414";
      workstationRun = run { "/etc/torbrowser.d/user.js" = userJs; } ''
        User=user
        PAMName=login
        Environment=MOZ_ENABLE_WAYLAND=1 XDG_SESSION_TYPE=wayland
        # A login shell, for Whonix's settings that point the browser to the Gateway's Tor
        # waypipe 0.9.2 outlives the browser, which would keep the VM on
        ExecStart=/bin/bash -lc "exec waypipe --no-gpu --vsock --socket 2:${port} server -- sh -c 'torbrowser; kill $$PPID'"
      '';

      launcher = pkgs.writeShellApplication {
        name = "tor-browser";
        runtimeInputs = with pkgs; [
          curl
          gnutar
          libnotify
          passt
          pv
          qemu_kvm
          socat
          systemd
          util-linux
          waypipe
          xz
          zenity
        ];
        text = ''
          state="''${XDG_DATA_HOME:-$HOME/.local/share}/whonix"
          vms="$state/vms"
          mkdir -p "$state"

          fail() {
            echo "tor-browser: $1" >&2
            notify-send -a "Tor Browser" "Tor Browser" "$1" || true
            exit 1
          }

          exec 9>"$state/lock"
          if [ "''${1:-}" = --update ]; then
            # Nothing to do while browsing
            flock -n 9 || exit 0
          else
            # A running update is dropped, to start right away
            systemctl --user stop tor-browser-update.service 2>/dev/null || true
            flock -n 9 || fail "Already running"
          fi

          # Nothing of the session on the disk: no core dumps, and the Workstation's changes in RAM
          ulimit -c 0
          export TMPDIR=/dev/shm

          dir=$(mktemp -d "''${XDG_RUNTIME_DIR:?}/whonix.XXXXXX")
          stop_gateway() {
            [ -n "''${gateway:-}" ] || return 0
            echo system_powerdown | socat -t1 - "UNIX-CONNECT:$dir/monitor" >/dev/null 2>&1 || true
            waitpid --timeout 30 "$gateway" 2>/dev/null || true
          }
          cleanup() {
            # The Gateway keeps its disk (Tor's entry relays): shut it down cleanly. An unfinished
            # update is dropped anyway
            [ -n "''${updating:-}" ] || stop_gateway
            jobs -p | xargs -r kill 2>/dev/null || true
            wait
            rm -r "''${dir:?}"
          }
          trap cleanup EXIT
          trap 'exit 130' INT TERM HUP

          # Hardware as in Whonix's libvirt domains: no clipboard sharing nor microphone. The VMs' only
          # link is a private one, and the Workstation has no other network
          vm() {
            local name="$1" peer="$2" disk="$3"
            shift 3
            # GRUB hangs without a graphics card
            exec qemu-system-x86_64 -name "Whonix-$name" -nodefaults -no-user-config -run-with exit-with-parent=on \
              -machine q35,accel=kvm,vmport=off,hpet=off,pit=off,dump-guest-core=off,mem-merge=off \
              -sandbox on,obsolete=deny,elevateprivileges=deny,spawn=deny,resourcecontrol=deny \
              -display none -device virtio-vga -device virtio-rng-pci -serial "file:$dir/$name.log" \
              -drive "file=$disk,if=virtio,discard=unmap" "$@" \
              -netdev "dgram,id=internal,local.type=unix,local.path=$dir/$name,remote.type=unix,remote.path=$dir/$peer" \
              -device virtio-net-pci,netdev=internal
          }
          start_gateway() {
            # Its internet access, without the host's own services (--no-map-gw). Ends with the VM
            passt --one-off --quiet --socket "$dir/passt" --ipv4-only \
              --address 10.0.2.15 --netmask 24 --gateway 10.0.2.2 --no-map-gw \
              --tcp-ports none --udp-ports none
            # Whonix expects the external network card first
            vm Gateway Workstation "$@" -m 1G -smp 2 -cpu host,pmu=off \
              -netdev "stream,id=external,server=off,addr.type=unix,addr.path=$dir/passt" \
              -device virtio-net-pci,netdev=external \
              -monitor "unix:$dir/monitor,server=on,wait=off" &
            gateway=$!
          }
          start_workstation() {
            vm Workstation Gateway "$@" -m 4G -smp 4 -cpu host,pmu=off,kvmclock=off &
            workstation=$!
          }

          # Goes to overlays, merged only once both VMs succeed: it can be interrupted
          update() {
            local images="$1" name
            updating=1
            for name in Gateway Workstation; do
              qemu-img create -q -f qcow2 -F qcow2 -b "$images/$name.qcow2" "$images/$name.new"
            done
            start_gateway "$images/Gateway.new" ${gatewayUpdate}
            wait "$gateway" || true
            grep -q updated "$dir/Gateway.log" || fail "Couldn't update the Gateway"
            start_gateway "$images/Gateway.new" ${credentials { }}
            start_workstation "$images/Workstation.new" ${workstationUpdate}
            wait "$workstation" || true
            grep -q updated "$dir/Workstation.log" || fail "Couldn't update the Workstation"
            stop_gateway
            wait "$gateway" || true
            gateway=
            for name in Gateway Workstation; do
              mv "$images/$name.new" "$images/$name.merge"
            done
            merge "$images"
            updating=
          }
          # A half-merged disk is broken: always finished, on the next start if need be
          merge() {
            local overlay
            trap "" INT TERM HUP
            for overlay in "$1"/*.merge; do
              [ -e "$overlay" ] || continue
              qemu-img commit -q "$overlay"
              rm "''${overlay:?}"
            done
            trap 'exit 130' INT TERM HUP
          }

          bar() { zenity --progress --auto-close --no-cancel --title "Tor Browser" --text "$1\nOnly needed once." "''${@:2}"; }
          progress() {
            tail --pid=$$ -f /dev/null | bar "$1" --pulsate &
            progress=$!
          }
          first_start() {
            local new="$state/new" name
            mkdir -p "$new"
            verify() { echo "${sha256}  $new/archive" | sha256sum --check --status; }
            if [ ! -e "$new/archive" ] || ! verify; then
              curl -fsSL https://www.whonix.org/download/libvirt/${version}/Whonix-LXQt-${version}.Intel_AMD64.qcow2.libvirt.xz |
                pv --numeric --size ${size} 2> >(bar "Downloading Whonix (2 GB)...") >"$new/archive" ||
                fail "Couldn't download Whonix"
              verify || fail "The download doesn't match its pinned hash"
            fi
            progress "Unpacking Whonix..."
            tar -C "$new" -xJSf "$new/archive"
            kill "$progress" || true
            cat "$new"/WHONIX_* | zenity --text-info --title "Whonix's license and disclaimer" \
              --width 800 --height 600 --checkbox "I have read and accept them" || fail "License not accepted"
            progress "Installing Whonix and its updates. This takes several minutes..."
            mkdir -p "$new/vms"
            # The originals are sparse files of 100 GB, which trip up copies and backups
            for name in Gateway Workstation; do
              qemu-img convert -O qcow2 "$new/Whonix-$name"-*.qcow2 "$new/vms/$name.qcow2"
            done
            update "$new/vms"
            mv "$new/vms" "$vms"
            rm -r "''${new:?}"
            kill "$progress" || true
          }

          merge "$vms"
          if [ "''${1:-}" = --update ]; then
            update "$vms"
            exit
          fi
          [ -e "$vms" ] || first_start

          notify-send -a "Tor Browser" -t 15000 "Tor Browser" "Starting..." || true
          shared="$HOME/Downloads/Tor Browser"
          mkdir -p "$shared"
          # The VM may only draw windows: no screen capture, clipboard snooping nor virtual keyboard
          waypipe --no-gpu --vsock --socket ${port} --secctx org.torproject.TorBrowser client &
          start_gateway "$vms/Gateway.qcow2" ${credentials { }}
          start_workstation "$vms/Workstation.qcow2" -snapshot ${workstationRun} \
            -device vhost-vsock-pci,guest-cid=${port} \
            -virtfs "local,path=$shared,mount_tag=shared,security_model=mapped-xattr" \
            -audiodev pa,id=audio -device ich9-intel-hda -device hda-output,audiodev=audio
          wait "$workstation" || true
        '';
      };
    in
    {
      options.modules.nixos.tor-browser = {
        enable = lib.mkEnableOption "Tor Browser in a disposable Whonix VM";
      };

      config = lib.mkIf cfg.enable {
        environment.systemPackages = [
          launcher
          (pkgs.makeDesktopItem {
            name = "tor-browser";
            desktopName = "Tor Browser";
            genericName = "Web Browser";
            exec = "tor-browser";
            icon = "tor-browser";
            startupWMClass = "Tor Browser";
            categories = [
              "Network"
              "WebBrowser"
            ];
          })
        ];

        systemd.user = {
          services.tor-browser-update = {
            description = "Update Tor Browser's Whonix VMs";
            unitConfig.ConditionPathExists = "%D/whonix/vms"; # Not before the first start
            serviceConfig = {
              Type = "oneshot";
              ExecStart = "${lib.getExe launcher} --update";
              # Only the launcher is told to stop, so it can finish merging
              KillMode = "mixed";
              TimeoutStopSec = "90s";
              Nice = 19;
              TimeoutStartSec = "1h"; # A VM that no longer boots would never end
            };
          };
          timers.tor-browser-update = {
            wantedBy = [ "timers.target" ];
            timerConfig = {
              OnCalendar = "daily";
              Persistent = true;
              RandomizedDelaySec = "1h";
            };
          };
        };
      };
    };
}
