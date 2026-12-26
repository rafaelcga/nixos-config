# Host-side kill switch: without the tunnel, traffic would leave with the home IP.
# Outside the containers, neither a failed tunnel nor a compromised one can bypass it
{
  flake.modules.nixos.containers =
    {
      config,
      lib,
      ...
    }:
    let
      cfg = config.modules.nixos.containers;
      proton = import ./_proton.nix;

      enabledVpns = lib.attrValues (lib.filterAttrs (_: vpn: vpn.enable) cfg.vpns);
      vpnContainerNames = map (vpn: vpn.containerName) (lib.attrValues cfg.vpns);

      vpnAddresses = map (vpn: cfg.services.${vpn.containerName}.address) enabledVpns;
      # Allowlists rather than denylists: any other source (VPN'd, new or made up) is dropped
      directContainers = lib.attrValues (
        lib.filterAttrs (
          name: containerConfig:
          containerConfig.enable && containerConfig.vpn == null && !lib.elem name vpnContainerNames
        ) cfg.services
      );
      directAddresses = map (containerConfig: containerConfig.address) directContainers;
      directIpv6Addresses = map (containerConfig: containerConfig.address6) directContainers;

      # Host side of an nspawn container's veth. Past 15 characters, systemd keeps 11 and
      # appends a hash (shorten_ifname in nspawn-network.c)
      portOf =
        containerConfig:
        let
          name = "vb-${containerConfig.name}";
        in
        if lib.stringLength name > 15 then "${lib.substring 0 11 name}*" else name;

      # Root in an nspawn container can change its address: pin each port to its own, else it
      # could borrow an allowed one. `forwarded`: addresses a VPN container also routes for
      mkPortRules = containerConfig: forwarded: ''
        iifname "${portOf containerConfig}" ip saddr ${cfg.bridge.ipv4.cidr} ip saddr != { ${
          toSet ([ containerConfig.address ] ++ forwarded)
        } } counter drop
        iifname "${portOf containerConfig}" arp saddr ip != { 0.0.0.0, ${containerConfig.address} } counter drop
        iifname "${portOf containerConfig}" ip6 saddr != { ::, fe80::/10, ${containerConfig.address6} } counter drop
      '';
      # OCI ones can't: podman gives them neither CAP_NET_ADMIN nor CAP_NET_RAW
      portRules = lib.concatMapStrings (
        vpn:
        let
          users = lib.attrValues vpn.users;
        in
        mkPortRules cfg.services.${vpn.containerName} (map (user: user.address) users)
        + lib.concatMapStrings (user: mkPortRules user [ ]) (
          lib.filter (user: user.engine == "nspawn") users
        )
      ) enabledVpns;

      lanSubnets = lib.filter (subnet: !lib.hasInfix ":" subnet) cfg.lanSubnets;

      toSet = lib.concatStringsSep ", ";
      fromBridgeToInternet = ''iifname "${cfg.bridge.name}" oifname "${config.modules.nixos.networking.defaultInterface}"'';
    in
    {
      networking.nftables.tables.vpn-antispoof = lib.mkIf (enabledVpns != [ ]) {
        family = "bridge";
        content = ''
          chain prerouting {
            type filter hook prerouting priority filter; policy accept;

            ${portRules}
          }
        '';
      };

      networking.nftables.tables.vpn-killswitch = lib.mkIf (enabledVpns != [ ]) {
        family = "inet";
        content = ''
          chain forward {
            type filter hook forward priority filter - 5; policy accept;

            # All but direct and VPN containers: LAN/VPN subnets only; the internet via a tunnel
            ${fromBridgeToInternet} ip saddr != { ${
              toSet (directAddresses ++ vpnAddresses)
            } } ip daddr != { ${toSet lanSubnets} } counter drop

            # The VPN containers themselves: only their WireGuard traffic to the endpoints
            ${fromBridgeToInternet} ip saddr { ${toSet vpnAddresses} } meta l4proto != udp counter drop
            ${fromBridgeToInternet} ip saddr { ${toSet vpnAddresses} } udp dport != ${toString proton.endpointPort} counter drop

            # IPv6 has no tunnel: only containers routed directly may use it
            ${fromBridgeToInternet} meta nfproto ipv6 ${
              lib.optionalString (directIpv6Addresses != [ ]) "ip6 saddr != { ${toSet directIpv6Addresses} }"
            } counter drop
          }
        '';
      };
    };
}
