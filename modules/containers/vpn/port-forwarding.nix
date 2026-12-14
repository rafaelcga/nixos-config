# NAT-PMP port forwarding: the VPN container keeps Proton's lease, DNATs the port to the
# container using it and shares the number through a host directory mounted in both.
# nspawn targets pick changes up from inside; OCI ones are restarted by the host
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
      proton = import ./_proton.nix;

      forwardingVpns = lib.filterAttrs (_: vpn: vpn.enable && vpn.portForwarding) cfg.vpns;
      targetOf = vpn: lib.head (lib.attrValues vpn.users);
      withTarget = engine: lib.filterAttrs (_: vpn: (targetOf vpn).engine == engine) forwardingVpns;

      # Same path in both containers
      portFileOf = vpn: (targetOf vpn).forwardedPort.file;
      portDirOf = vpn: dirOf (portFileOf vpn);
      # `KEY=port`, for `environmentVariable`
      envFileOf = vpn: "${portDirOf vpn}/env";
      envVarOf = vpn: (targetOf vpn).forwardedPort.environmentVariable;

      # Proton's lease time; renewed well before it runs out
      leaseSeconds = 60;
      renewSeconds = 45;

      mkForwarder =
        vpn:
        let
          portFile = portFileOf vpn;
        in
        pkgs.writeShellApplication {
          name = "forwarded-port";
          runtimeInputs = with pkgs; [
            coreutils
            gnugrep
            gnused
            libnatpmp
            nftables
          ];
          text = ''
            # Proton maps the same random port for both, whatever is asked: 1 and 0 are placeholders
            request() {
              local output
              output="$(natpmpc -g ${proton.gateway} -a 1 0 "$1" ${toString leaseSeconds} 2>&1)" || true
              sed -n 's/^Mapped public port \([0-9]\+\) protocol .*/\1/p' <<<"$output" | grep . || {
                echo "NAT-PMP $1 request failed: $output" >&2
                return 1
              }
            }

            # Atomic: watched for changes
            publish() {
              echo "$2" >"$1.tmp"
              mv "$1.tmp" "$1"
            }

            current=""
            while true; do
              udp="$(request udp)"
              tcp="$(request tcp)"
              if [[ $udp != "$tcp" ]]; then
                echo "Different UDP ($udp) and TCP ($tcp) ports" >&2
                exit 1
              fi

              if [[ $tcp != "$current" ]]; then
                echo "Forwarding port $tcp to ${(targetOf vpn).address}"
                nft -f - <<EOF
            table ip forwarded-port
            delete table ip forwarded-port
            table ip forwarded-port {
              chain prerouting {
                type nat hook prerouting priority dstnat; policy accept;
                iifname "${proton.interface}" meta l4proto { tcp, udp } th dport $tcp dnat to ${(targetOf vpn).address}
              }
            }
            EOF
                ${lib.optionalString (
                  envVarOf vpn != null
                ) ''publish "${envFileOf vpn}" "${envVarOf vpn}=$tcp"''}
                # Last: its change restarts the container using it
                publish "${portFile}" "$tcp"
                current="$tcp"
              fi

              sleep ${toString renewSeconds}
            done
          '';
        };
    in
    {
      assertions = lib.mapAttrsToList (name: vpn: {
        assertion = lib.length (lib.attrNames vpn.users) == 1;
        message = ''
          modules.nixos.containers.vpns.${name}: port forwarding needs exactly one container
          using it, not: ${toString (lib.attrNames vpn.users)}
        '';
      }) forwardingVpns;

      systemd.services = lib.mkMerge [
        # Mount source; a stale port would be picked up by the container using it. podman
        # needs the env file to exist
        (lib.mapAttrs' (
          _: vpn:
          lib.nameValuePair cfg.services.${vpn.containerName}.serviceName {
            preStart = lib.mkBefore (
              ''
                rm -f ${vpn.portDir}/${baseNameOf (portFileOf vpn)}
                mkdir -p ${vpn.portDir}
              ''
              + lib.optionalString (envVarOf vpn != null) ''
                : >${vpn.portDir}/${baseNameOf (envFileOf vpn)}
              ''
            );
          }
        ) forwardingVpns)
        # OCI: restarted to pick a new port up
        (lib.mapAttrs' (
          name: vpn:
          lib.nameValuePair "vpn-port-${name}" {
            description = "Restart ${(targetOf vpn).name} on a new forwarded port";
            serviceConfig = {
              Type = "oneshot";
              ExecStart = "${lib.getExe' config.systemd.package "systemctl"} try-restart ${(targetOf vpn).unitName}";
            };
          }
        ) (withTarget "oci"))
      ];

      # Not at boot: the containers read it when they start
      systemd.paths = lib.mapAttrs' (
        name: vpn:
        lib.nameValuePair "vpn-port-${name}" {
          wantedBy = [ "paths.target" ];
          pathConfig.PathChanged = "${vpn.portDir}/${baseNameOf (portFileOf vpn)}";
        }
      ) (withTarget "oci");

      virtualisation.oci-containers.containers = lib.mapAttrs' (
        _: vpn:
        lib.nameValuePair (targetOf vpn).name {
          volumes = [ "${vpn.portDir}:${portDirOf vpn}:ro" ];
          environmentFiles = lib.optional (
            envVarOf vpn != null
          ) "${vpn.portDir}/${baseNameOf (envFileOf vpn)}";
        }
      ) (withTarget "oci");

      containers = lib.mkMerge [
        # The VPN container: keeps the lease and forwards the port
        (lib.mapAttrs' (
          _: vpn:
          lib.nameValuePair vpn.containerName {
            bindMounts.${portDirOf vpn} = {
              hostPath = vpn.portDir;
              isReadOnly = false;
            };

            config.systemd.services.forwarded-port =
              let
                tunnel = [ "wg-quick-${proton.interface}.service" ];
              in
              {
                description = "Keep a port forwarded through ${proton.interface} with NAT-PMP";
                after = tunnel;
                bindsTo = tunnel;
                wantedBy = tunnel;
                serviceConfig = {
                  ExecStart = lib.getExe (mkForwarder vpn);
                  Restart = "always";
                  RestartSec = 10;
                };
              };
          }
        ) forwardingVpns)
        # nspawn: opens the port and restarts its `restartUnits` on change
        (lib.concatMapAttrs (
          _: vpn:
          let
            target = targetOf vpn;
            portFile = portFileOf vpn;
          in
          {
            ${target.name} = {
              bindMounts.${portDirOf vpn} = {
                hostPath = vpn.portDir;
                isReadOnly = true;
              };

              config = {
                # Run on every firewall (re)load
                networking.firewall.extraCommands = ''
                  port="$(cat ${portFile} 2>/dev/null)" || port=""
                  case "$port" in
                    "" | *[!0-9]*) ;;
                    *)
                      iptables -w -A nixos-fw -p tcp --dport "$port" -j nixos-fw-accept
                      iptables -w -A nixos-fw -p udp --dport "$port" -j nixos-fw-accept
                      ;;
                  esac
                '';

                # Not at boot: the units read it when they start
                systemd.paths.forwarded-port = {
                  wantedBy = [ "paths.target" ];
                  pathConfig.PathChanged = portFile;
                };
                systemd.services.forwarded-port = {
                  description = "Apply a new forwarded port";
                  serviceConfig.Type = "oneshot";
                  script = ''
                    systemctl reload firewall.service
                  ''
                  + lib.optionalString (target.forwardedPort.restartUnits != [ ]) ''
                    systemctl try-restart ${lib.escapeShellArgs target.forwardedPort.restartUnits}
                  ''
                  + lib.optionalString (target.forwardedPort.command != "") ''
                    PORT="$(< ${portFile})"
                    export PORT
                    ${target.forwardedPort.command}
                  '';
                };
              };
            };
          }
        ) (withTarget "nspawn"))
      ];
    };
}
