{
  flake.modules.nixos.containers =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      cfg_containers = config.modules.nixos.containers.services;
      cfg = cfg_containers.proton-vpn;
      cfg_bridge = config.modules.nixos.containers.bridge;

      wireguardInterface = "wg-proton";
      # Port of the Proton WireGuard endpoint
      endpointPort = 51820;
      # Proton's resolver, for the VPN and VPN'd OCI containers (through the tunnel)
      tunnelDns = "10.2.0.1";

      # Subnets bypassing the (IPv4-only) tunnel: LAN, home VPN, containers
      lanSubnets = lib.filter (
        subnet: !lib.hasInfix ":" subnet
      ) config.modules.nixos.containers.lanSubnets;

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
    in
    lib.mkMerge [
      {
        modules.nixos.containers.services.proton-vpn = {
          uid = 5;
          enable = anyBehindVpn;
          secrets = lib.genAttrs [
            "wireguard/proton/public_key"
            "wireguard/proton/private_key"
            "wireguard/proton/endpoint"
          ] (_: { });
          # Restarted on key rotation; the bound VPN'd containers restart too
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
      }
      (lib.mkIf cfg.enable {
        # 1. Lifecycle for both nspawn and OCI containers
        systemd.services = lib.mkMerge [
          (
            let
              mkDep =
                _: containerConfig:
                let
                  deps = [ cfg.unitName ];
                in
                lib.nameValuePair containerConfig.serviceName {
                  after = deps;
                  requires = deps;
                  bindsTo = [ cfg.unitName ];
                };
            in
            lib.mapAttrs' mkDep (nspawnBehindVpn // ociBehindVpn)
          )
          # A handshake sent before the host's masquerade applies is tracked un-NATed, and
          # WireGuard's retries keep that entry alive: the tunnel never comes up
          {
            ${cfg.serviceName} = {
              after = [
                "nftables.service"
                "network-online.target"
              ];
              wants = [ "network-online.target" ];
            };
          }
        ];

        # 2. nspawn: route through the VPN container
        containers =
          let
            vpnContainerConfig = {
              proton-vpn = {
                enableTun = true;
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

            modifiedConfigs = lib.mapAttrs (_: _: {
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

        # 3. OCI: on the bridge like the nspawn ones, gatewayed by the VPN container
        modules.nixos.containers.ociNetworks.containers-vpn = lib.mkIf (ociBehindVpn != { }) {
          gateway = cfg.address;
          # IPv4-only: Proton only assigns 10.2.0.2/32 (the kill switch drops IPv6 anyway)
          ipv6 = false;
        };

        virtualisation.oci-containers.containers = lib.mapAttrs (_: _: {
          extraOptions = [ "--dns=${tunnelDns}" ];
        }) ociBehindVpn;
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
                name: containerConfig: name != cfg.name && containerConfig.enable && !containerConfig.behindVpn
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
    ];
}
