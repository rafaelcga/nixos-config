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

      enabledVpns = lib.filterAttrs (_: vpn: vpn.enable) cfg.vpns;
      vpnContainer = vpn: cfg.services.${vpn.containerName};

      # Containers behind an enabled VPN, by name, mapped with `f vpn containerConfig`
      mapUsers =
        engine: f:
        lib.concatMapAttrs (
          _: vpn:
          lib.mapAttrs (_: f vpn) (
            lib.filterAttrs (_: containerConfig: containerConfig.engine == engine) vpn.users
          )
        ) enabledVpns;

      # Subnets bypassing the (IPv4-only) tunnel: LAN, home VPN, containers
      lanSubnets = lib.filter (subnet: !lib.hasInfix ":" subnet) cfg.lanSubnets;

      mkWireguardConfig =
        vpn:
        let
          placeholder = key: config.sops.placeholder."${vpn.secretsPrefix}/${key}";

          # wg-quick tunnels all but routes more specific than the default (the
          # bridge): look up the LAN and home VPN explicitly. Kill switch: on the host
          mkLookupRules =
            action:
            lib.concatMapStringsSep "\n" (
              block: "${lib.getExe' pkgs.iproute2 "ip"} rule ${action} to ${block} lookup main prio 2500"
            ) lanSubnets;
        in
        ''
          [Interface]
          PrivateKey = ${placeholder "private_key"}
          Address = ${proton.address}
          DNS = ${proton.gateway}
          MTU = 1420
          FwMark = ${toString proton.endpointPort}
          PostUp = ${pkgs.writeShellScript "wg_containers_postup.sh" (mkLookupRules "add")}
          PostDown = ${pkgs.writeShellScript "wg_containers_postdown.sh" (mkLookupRules "del")}

          [Peer]
          PublicKey = ${placeholder "public_key"}
          AllowedIPs = 0.0.0.0/0, ::/0
          Endpoint = ${placeholder "endpoint"}:${toString proton.endpointPort}
          PersistentKeepalive = 25
        '';
      configName = vpn: "${vpn.containerName}/${proton.interface}.conf";
    in
    {
      # Top-level keys stay static: `vpns` is defined here too
      modules.nixos.containers = {
        # Masks traffic
        vpns.mask.uid = 5;

        services = lib.mapAttrs' (
          _: vpn:
          lib.nameValuePair vpn.containerName {
            inherit (vpn) uid enable;
            secrets = lib.genAttrs (map (key: "${vpn.secretsPrefix}/${key}") [
              "public_key"
              "private_key"
              "endpoint"
            ]) (_: { });
            # Restarted on key rotation; the bound containers restart too
            templates.${configName vpn}.content = mkWireguardConfig vpn;
          }
        ) cfg.vpns;

        # OCI: on the bridge like the nspawn ones, gatewayed by the VPN container
        ociNetworks = lib.mapAttrs' (
          name: vpn:
          lib.nameValuePair "containers-vpn-${name}" {
            gateway = (vpnContainer vpn).address;
            # IPv4-only: Proton only assigns 10.2.0.2/32 (the kill switch drops IPv6 anyway)
            ipv6 = false;
          }
        ) (lib.filterAttrs (_: vpn: lib.any (c: c.engine == "oci") (lib.attrValues vpn.users)) enabledVpns);
      };

      systemd.services = lib.mkMerge [
        # Containers live and die with their VPN
        (lib.concatMapAttrs (
          _: vpn:
          let
            deps = [ (vpnContainer vpn).unitName ];
          in
          lib.mapAttrs' (
            _: containerConfig:
            lib.nameValuePair containerConfig.serviceName {
              after = deps;
              requires = deps;
              bindsTo = deps;
            }
          ) vpn.users
        ) enabledVpns)
        # A handshake sent before the host's masquerade applies is tracked un-NATed, and
        # WireGuard's retries keep that entry alive: the tunnel never comes up
        (lib.mapAttrs' (
          _: vpn:
          lib.nameValuePair (vpnContainer vpn).serviceName {
            after = [
              "nftables.service"
              "network-online.target"
            ];
            wants = [ "network-online.target" ];
          }
        ) enabledVpns)
      ];

      containers = lib.mkMerge [
        (lib.mapAttrs' (
          _: vpn:
          lib.nameValuePair vpn.containerName {
            enableTun = true;
            config = {
              # IPv6 would bypass the tunnel: no route out (see the kill switch)
              systemd.network.networks."10-bridge".routes = lib.mkForce [ ];
              networking = {
                nat = {
                  enable = true;
                  externalInterface = proton.interface;
                  internalInterfaces = [ "eth0" ];
                };
                wg-quick.interfaces.${proton.interface}.configFile = config.sops.templates.${configName vpn}.path;
              };
            };
          }
        ) enabledVpns)
        # nspawn: routed through the VPN container
        (mapUsers "nspawn" (
          vpn: _: {
            config.systemd.network.networks."10-bridge" = {
              networkConfig.Gateway = lib.mkForce (vpnContainer vpn).address;
              routes = lib.mkForce [ ];
            };
          }
        ))
      ];

      virtualisation.oci-containers.containers = mapUsers "oci" (
        _: _: {
          extraOptions = [ "--dns=${proton.gateway}" ];
        }
      );
    };
}
