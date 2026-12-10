# Fixed by Proton's WireGuard configs
{
  interface = "wg-proton";
  address = "10.2.0.2/32";
  # Port of the WireGuard endpoints
  endpointPort = 51820;
  # Tunnel gateway: resolver and NAT-PMP server
  gateway = "10.2.0.1";
}
