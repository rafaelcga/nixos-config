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

      addressesOf = containers: map (containerConfig: containerConfig.address) containers;
      behindVpnAddresses = addressesOf (lib.concatMap (vpn: lib.attrValues vpn.users) enabledVpns);
      vpnAddresses = map (vpn: cfg.services.${vpn.containerName}.address) enabledVpns;
      # Allowlist rather than denylist: any other source (VPN'd or new) is dropped
      directIpv6Addresses = lib.mapAttrsToList (_: containerConfig: containerConfig.address6) (
        lib.filterAttrs (
          name: containerConfig:
          containerConfig.enable && containerConfig.vpn == null && !lib.elem name vpnContainerNames
        ) cfg.services
      );

      lanSubnets = lib.filter (subnet: !lib.hasInfix ":" subnet) cfg.lanSubnets;

      toSet = lib.concatStringsSep ", ";
      fromBridgeToInternet = ''iifname "${cfg.bridge.name}" oifname "${config.modules.nixos.networking.defaultInterface}"'';
    in
    {
      networking.nftables.tables.vpn-killswitch = lib.mkIf (enabledVpns != [ ]) {
        family = "inet";
        content = ''
          chain forward {
            type filter hook forward priority filter - 5; policy accept;

            # VPN'd containers: LAN/VPN subnets only; the internet via their tunnel
            ${fromBridgeToInternet} ip saddr { ${toSet behindVpnAddresses} } ip daddr != { ${toSet lanSubnets} } counter drop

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
