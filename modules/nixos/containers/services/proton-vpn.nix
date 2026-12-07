{
  config,
  inputs,
  lib,
  pkgs,
  ...
}:
let
  cfg_containers = config.modules.nixos.containers.services;
  cfg = cfg_containers.proton-vpn;
  cfg_bridge = config.modules.nixos.containers.bridge;

  utils = import "${inputs.self}/lib/utils.nix" { inherit lib; };

  wireguardInterface = "wg-proton";
  # Port of the Proton WireGuard endpoint
  endpointPort = 51820;
  # Proton's resolver, for the VPN and VPN'd OCI containers (through the tunnel)
  tunnelDns = "10.2.0.1";

  # Subnets bypassing the (IPv4-only) tunnel: LAN, home VPN, containers
  lanSubnets = lib.filter (
    subnet: !lib.hasInfix ":" subnet
  ) config.modules.nixos.containers.lanSubnets;

  # IPv4-only: Proton only assigns 10.2.0.2/32. VPN'd containers get no IPv6 route,
  # and the kill switch drops their IPv6 anyway
  #
  # Podman macvlan on the bridge for VPN'd OCI containers, gatewayed by the VPN one.
  # Named by a hash of its definition, so `--ignore` never keeps a stale network
  ociNetworkArgs = [
    "-d"
    "macvlan"
    "--disable-dns"
    "-o"
    "parent=${cfg_bridge.name}"
    "--subnet"
    "${cfg_bridge.ipv4.address}/${toString cfg_bridge.ipv4.mask}"
    "--gateway"
    cfg.address
  ];
  ociNetworkPrefix = "${cfg_bridge.name}-vpn";
  ociNetwork = "${ociNetworkPrefix}-${
    builtins.substring 0 8 (builtins.hashString "sha256" (builtins.toJSON ociNetworkArgs))
  }";

  # Host-side macvlan shim: a parent can't reach its macvlan children, so the host
  # (browser proxy, etc.) needs it. `uid`s must stay below `shimOffset` (asserted)
  shimName = "vpn-shim";
  shimOffset = 250;
  shimAddress = utils.addToAddress cfg_bridge.ipv4.host shimOffset;

  mkBehindVpn =
    engine:
    let
      doKeep =
        name: containerConfig:
        name != cfg.name
        && containerConfig.enable
        && containerConfig.behindVpn
        && containerConfig.engine == engine;
    in
    lib.filterAttrs doKeep cfg_containers;

  nspawnBehindVpn = mkBehindVpn "nspawn";
  ociBehindVpn = mkBehindVpn "oci";

  anyBehindVpn = (nspawnBehindVpn != { }) || (ociBehindVpn != { });

  # Host ports for VPN'd OCI containers: macvlan can't use `podman -p`, so a host socket
  # proxy forwards <host>:hostPort -> <container ip>:containerPort (via the vpn-shim)
  ociProxies = lib.concatLists (
    lib.mapAttrsToList (
      name: containerConfig:
      map (mapping: {
        inherit name;
        inherit (mapping) hostPort containerPort;
        inherit (containerConfig) address;
        unit = "vpn-proxy-${name}-${mapping.service}";
      }) containerConfig.portMappings
    ) ociBehindVpn
  );
in
lib.mkMerge [
  {
    modules.nixos.containers.services.proton-vpn = {
      uid = 5;
      enable = anyBehindVpn;
    };
  }
  (lib.mkIf cfg.enable {
    assertions = [
      {
        assertion = lib.all (containerConfig: containerConfig.uid < shimOffset) (
          lib.attrValues cfg_containers
        );
        message = "modules.nixos.containers: container uids must be below ${toString shimOffset}, which is reserved for ${shimName}";
      }
    ];

    sops = {
      secrets = {
        "wireguard/proton/public_key" = { };
        "wireguard/proton/private_key" = { };
        "wireguard/proton/endpoint" = { };
      };

      templates."${wireguardInterface}.conf".content =
        let
          # wg-quick tunnels all but routes more specific than the default (the
          # bridge): look up the LAN and home VPN explicitly. Kill switch: on the host
          mkLookupRules =
            action:
            lib.concatMapStringsSep "\n" (
              block: "${lib.getExe' pkgs.iproute2 "ip"} rule ${action} to ${block} lookup main prio 2500"
            ) lanSubnets;

          postUpFile = pkgs.writeShellScript "wg_containers_postup.sh" (mkLookupRules "add");
          postDownFile = pkgs.writeShellScript "wg_containers_postdown.sh" (mkLookupRules "del");
        in
        ''
          [Interface]
          PrivateKey = ${config.sops.placeholder."wireguard/proton/private_key"}
          Address = 10.2.0.2/32
          DNS = ${tunnelDns}
          MTU = 1420
          FwMark = 51820
          PostUp = ${postUpFile}
          PostDown = ${postDownFile}

          [Peer]
          PublicKey = ${config.sops.placeholder."wireguard/proton/public_key"}
          AllowedIPs = 0.0.0.0/0, ::/0
          Endpoint = ${config.sops.placeholder."wireguard/proton/endpoint"}:${toString endpointPort}
          PersistentKeepalive = 25
        '';
    };

    # 1. Lifecycle for both nspawn and OCI containers
    systemd.services = lib.mkMerge [
      # Create the macvlan network as root once the bridge exists; drop stale ones
      (lib.mkIf (ociBehindVpn != { }) {
        "podman-network-vpn" = {
          description = "Create Podman network for VPN routed containers";
          after = [
            "systemd-networkd.service"
            "container@proton-vpn.service"
          ];
          requires = [ "container@proton-vpn.service" ];
          wantedBy = [ "multi-user.target" ];
          path = [
            pkgs.podman
            pkgs.iproute2
            pkgs.coreutils
            pkgs.gnugrep
          ];
          serviceConfig = {
            Type = "oneshot";
            RemainAfterExit = true;
          };
          script = ''
            # networkd creates the bridge asynchronously; wait for it
            for _ in $(seq 1 30); do
              ip link show ${cfg_bridge.name} >/dev/null 2>&1 && break
              sleep 1
            done
            ip link show ${cfg_bridge.name} >/dev/null

            podman network create --ignore ${lib.escapeShellArgs ociNetworkArgs} ${ociNetwork}

            # Remove old networks (incl. the unhashed one); in-use ones are kept
            for net in $(podman network ls --format '{{.Name}}' \
              | grep -E '^${ociNetworkPrefix}(-[0-9a-f]{8})?$' \
              | grep -vx '${ociNetwork}' || true); do
              podman network rm "$net" || true
            done
          '';
        };
      })
      # Host-side TCP proxies replacing the unavailable `-p` port publishing
      (lib.listToAttrs (
        lib.map (
          proxy:
          lib.nameValuePair proxy.unit {
            description = "Forward :${toString proxy.hostPort} to ${proxy.name} behind the VPN";
            requires = [ "podman-${proxy.name}.service" ];
            after = [
              "podman-${proxy.name}.service"
              "${proxy.unit}.socket"
            ];
            serviceConfig = {
              ExecStart = "${config.systemd.package}/lib/systemd/systemd-socket-proxyd --exit-idle-time=5min ${proxy.address}:${toString proxy.containerPort}";
              PrivateTmp = true;
              DynamicUser = true;
            };
          }
        ) ociProxies
      ))
      (
        let
          vpnContainer = "container@proton-vpn.service";

          mkNspawnDep =
            name: _:
            lib.nameValuePair "container@${name}" {
              after = [ vpnContainer ];
              requires = [ vpnContainer ];
              bindsTo = [ vpnContainer ];
            };

          mkOciDep =
            name: _:
            lib.nameValuePair "podman-${name}" {
              after = [
                vpnContainer
                "podman-network-vpn.service"
              ];
              requires = [
                vpnContainer
                "podman-network-vpn.service"
              ];
              bindsTo = [ vpnContainer ];
            };
        in
        lib.listToAttrs (
          (lib.mapAttrsToList mkNspawnDep nspawnBehindVpn) ++ (lib.mapAttrsToList mkOciDep ociBehindVpn)
        )
      )
      # A handshake sent before the host's masquerade applies is tracked un-NATed, and
      # WireGuard's retries keep that entry alive: the tunnel never comes up
      {
        "container@proton-vpn" = {
          after = [
            "nftables.service"
            "network-online.target"
          ];
          wants = [ "network-online.target" ];
        };

        # Deletes only un-NATed tunnel flows (reply still to the container's address)
        vpn-conntrack-watchdog = {
          description = "Drop un-NATed WireGuard conntrack entries of the VPN container";
          wantedBy = [ "multi-user.target" ];
          after = [ "container@proton-vpn.service" ];
          path = [ pkgs.conntrack-tools ];
          script = ''
            filter=(-p udp --orig-src ${cfg.address} --reply-dst ${cfg.address} --orig-port-dst ${toString endpointPort})
            while true; do
              if conntrack -L "''${filter[@]}" 2>/dev/null | grep -q .; then
                echo "Deleting un-NATed tunnel flow"
                conntrack -D "''${filter[@]}" || true
              fi
              sleep 30
            done
          '';
          serviceConfig = {
            Restart = "always";
            RestartSec = "30s";
          };
        };
      }
    ];

    systemd.sockets = lib.listToAttrs (
      lib.map (
        proxy:
        lib.nameValuePair proxy.unit {
          wantedBy = [ "sockets.target" ];
          listenStreams = [ "0.0.0.0:${toString proxy.hostPort}" ];
        }
      ) ociProxies
    );

    # Host-side macvlan shim (see `shimName`)
    systemd.network = lib.mkIf (ociBehindVpn != { }) {
      netdevs."25-${shimName}" = {
        netdevConfig = {
          Kind = "macvlan";
          Name = shimName;
        };
        macvlanConfig.Mode = "bridge";
      };

      # Attach the shim to the bridge (merges with the existing 30-<bridge> unit)
      networks."30-${cfg_bridge.name}".networkConfig.MACVLAN = shimName;

      networks."31-${shimName}" = {
        matchConfig.Name = shimName;
        networkConfig.ConfigureWithoutCarrier = true;
        addresses = [ { Address = "${shimAddress}/32"; } ];
        # More specific /32 routes beat the connected bridge route
        routes = lib.map (containerConfig: {
          Destination = "${containerConfig.address}/32";
          PreferredSource = shimAddress;
          Scope = "link";
        }) (lib.attrValues ociBehindVpn);
        linkConfig.RequiredForOnline = "no";
      };
    };

    # 2. nspawn: route through the VPN container
    containers =
      let
        vpnContainerConfig = {
          proton-vpn = {
            enableTun = true;
            bindMounts = {
              "${config.sops.templates."${wireguardInterface}.conf".path}".isReadOnly = true;
            };
            # IPv6 would bypass the tunnel: no route out (see the kill switch)
            config.systemd.network.networks."10-bridge".routes = lib.mkForce [ ];
            config.networking = {
              nat = {
                enable = true;
                externalInterface = wireguardInterface;
                internalInterfaces = [ "eth0" ];
              };
              wg-quick.interfaces."${wireguardInterface}".configFile =
                config.sops.templates."${wireguardInterface}.conf".path;
            };
          };
        };

        modifiedConfigs = lib.mapAttrs (name: _: {
          config.systemd.network.networks."10-bridge" = {
            networkConfig.Gateway = lib.mkForce cfg.address;
            routes = lib.mkForce [ ];
          };
        }) nspawnBehindVpn;
      in
      lib.mkMerge [
        vpnContainerConfig
        modifiedConfigs
      ];

    # 3. OCI: attach to the VPN macvlan network
    virtualisation.oci-containers.containers = lib.mapAttrs (name: containerConfig: {
      podman.user = lib.mkForce "root";
      ports = lib.mkForce [ ];
      extraOptions = [
        "--network=${ociNetwork}"
        "--ip=${containerConfig.address}"
        "--dns=${tunnelDns}"
      ];
    }) ociBehindVpn;
  })
  # Restart on key rotation; the bound VPN'd containers restart too
  (lib.mkIf cfg.enable {
    sops.templates."${wireguardInterface}.conf".restartUnits = [ "container@proton-vpn.service" ];
  })
  # Host-side kill switch: without the tunnel, traffic would leave with the home IP.
  # Outside the container, neither a failed tunnel nor a compromised one can bypass it
  (lib.mkIf cfg.enable {
    networking.nftables.tables.vpn-killswitch =
      let
        inherit (config.modules.nixos.networking) defaultInterface;
        behindVpnAddresses = lib.mapAttrsToList (_: containerConfig: containerConfig.address) (
          nspawnBehindVpn // ociBehindVpn
        );
        # Allowlist rather than denylist: any other source (VPN'd or new) is dropped
        directIpv6Addresses = lib.mapAttrsToList (_: containerConfig: containerConfig.address6) (
          lib.filterAttrs (
            name: containerConfig:
            name != cfg.name
            && containerConfig.enable
            && !containerConfig.behindVpn
            && containerConfig.engine == "nspawn"
          ) cfg_containers
        );
        toSet = lib.concatStringsSep ", ";
        fromBridgeToInternet = ''iifname "${cfg_bridge.name}" oifname "${defaultInterface}"'';
      in
      {
        family = "inet";
        content = ''
          chain forward {
            type filter hook forward priority filter - 5; policy accept;

            # VPN'd containers: LAN/VPN subnets only; the internet via the tunnel
            ${fromBridgeToInternet} ip saddr { ${toSet behindVpnAddresses} } ip daddr != { ${toSet lanSubnets} } counter drop

            # The VPN container itself: only its WireGuard traffic to the endpoint
            ${fromBridgeToInternet} ip saddr ${cfg.address} meta l4proto != udp counter drop
            ${fromBridgeToInternet} ip saddr ${cfg.address} udp dport != ${toString endpointPort} counter drop

            # IPv6 has no tunnel: only containers routed directly may use it
            ${fromBridgeToInternet} meta nfproto ipv6 ${
              lib.optionalString (directIpv6Addresses != [ ]) "ip6 saddr != { ${toSet directIpv6Addresses} }"
            } counter drop
          }
        '';
      };
  })
]
