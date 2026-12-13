# Every host in the top-level `hosts` is a peer
{ config, lib, ... }:
let
  inherit (config) hosts;
in
{
  flake.modules.nixos.home-vpn = lib.mkMerge [
    (
      {
        config,
        lib,
        ...
      }:
      let
        localLib = config.lib.local;
        inherit (config.modules.nixos.networking) defaultInterface;
        cfg = config.modules.nixos.home-vpn;

        inherit (config.networking) hostName;
        sortedPeers = lib.sort lib.lessThan (lib.attrNames hosts);
        clientPeers = lib.remove cfg.serverHostName sortedPeers;
        peers = [ cfg.serverHostName ] ++ clientPeers;

        networkIps =
          let
            # imap1: 1-based index
            mkValuePairs = index: name: {
              inherit name;
              value = localLib.addToLastOctet cfg.network.address index;
            };
          in
          lib.listToAttrs (lib.imap1 mkValuePairs peers);

        placeholderKey = host: kind: config.sops.placeholder."wireguard/home_vpn/${host}/${kind}_key";

        networkOpts =
          { config, ... }:
          {
            options = {
              address = lib.mkOption {
                type = lib.types.str;
                default = "10.200.200.0";
                description = "WireGuard home network IP";
              };

              mask = lib.mkOption {
                type = lib.types.int;
                default = 24;
                apply = toString;
                description = "Subnet mask for the WireGuard home network";
              };

              subnet = lib.mkOption {
                type = lib.types.str;
                readOnly = true;
                internal = true;
                default = "${config.address}/${config.mask}";
                description = "WireGuard home network subnet";
              };
            };
          };
      in
      {
        options.modules.nixos.home-vpn = {
          enable = lib.mkEnableOption "Enable remote access home VPN";

          interfaceName = lib.mkOption {
            type = lib.types.str;
            default = "wg-home";
            description = "Name of the WireGuard interface";
          };

          serverHostName = lib.mkOption {
            type = lib.types.nullOr lib.types.str;
            default = null;
            description = "Name of the peer that will act as server";
          };

          network = lib.mkOption {
            type = lib.types.submodule networkOpts;
            default = { };
            description = "Configuration of the WireGuard network";
          };

          listenPort = lib.mkOption {
            type = lib.types.port;
            default = 51820;
            description = "Listening port of the server in the WireGuard VPN";
          };

          isVpnServer = lib.mkOption {
            type = lib.types.bool;
            readOnly = true;
            internal = true;
            description = "Whether host acts as WireGuard server";

            default = config.networking.hostName == cfg.serverHostName;
          };
        };

        config = lib.mkIf cfg.enable (
          lib.mkMerge [
            {
              assertions = [
                {
                  assertion = cfg.serverHostName != null && lib.elem cfg.serverHostName (lib.attrNames hosts);
                  message = ''
                    The specified `serverHostName` (${cfg.serverHostName}) is not
                    a valid host.
                  '';
                }
              ];

              sops = {
                secrets =
                  let
                    inherit (config.modules.nixos.sops-nix) commonSopsFile;

                    # Shared public keys; private ones only in secrets/<host>.yaml
                    mkPeerSecrets =
                      peer: _:
                      let
                        basePath = "wireguard/home_vpn/${peer}";
                      in
                      {
                        "${basePath}/public_key".sopsFile = commonSopsFile;
                      }
                      // lib.optionalAttrs (peer == config.networking.hostName) {
                        "${basePath}/private_key" = { };
                      };
                  in
                  lib.concatMapAttrs mkPeerSecrets hosts;
              };
            }
            (lib.mkIf cfg.isVpnServer {
              sops.templates."wireguard/${cfg.interfaceName}.conf" = {
                content =
                  let
                    clientIps = lib.filterAttrs (hostName: _: lib.elem hostName clientPeers) networkIps;
                    mkClientPeer = hostName: peerIp: ''
                      [Peer]
                      PublicKey = ${placeholderKey hostName "public"}
                      AllowedIPs = ${peerIp}/32
                    '';
                  in
                  ''
                    [Interface]
                    PrivateKey = ${placeholderKey hostName "private"}
                    Address = ${networkIps.${hostName}}/${cfg.network.mask}
                    ListenPort = ${toString cfg.listenPort}
                  ''
                  + lib.concatStringsSep "\n" (lib.mapAttrsToList mkClientPeer clientIps);
                # Reload the interface when a rotated key changes
                restartUnits = [ "wg-quick-${cfg.interfaceName}.service" ];
              };

              networking = {
                nat = {
                  enable = true;
                  enableIPv6 = true;
                  externalInterface = defaultInterface;
                  internalInterfaces = [ cfg.interfaceName ];
                };

                wg-quick.interfaces."${cfg.interfaceName}" = {
                  autostart = true;
                  configFile = config.sops.templates."wireguard/${cfg.interfaceName}.conf".path;
                };

                firewall.allowedUDPPorts = [ cfg.listenPort ];
              };
            })
            (lib.mkIf (!cfg.isVpnServer) {
              # Secrets for the profile below, substituted by envsubst
              sops.templates."wireguard/${cfg.interfaceName}.env" = {
                content = ''
                  WG_PRIVATE_KEY=${placeholderKey hostName "private"}
                  WG_SERVER_PUBLIC_KEY=${placeholderKey cfg.serverHostName "public"}
                  WG_ENDPOINT=vpn.${config.sops.placeholder."web_domain"}:${toString cfg.listenPort}
                '';
                # Rewrite the profile when a rotated key changes
                restartUnits = [ "NetworkManager-ensure-profiles.service" ];
              };

              networking = {
                firewall.checkReversePath = "loose";

                # Full tunnel to the server, only brought up by hand
                networkmanager.ensureProfiles = {
                  environmentFiles = [ config.sops.templates."wireguard/${cfg.interfaceName}.env".path ];
                  profiles.${cfg.interfaceName} = {
                    connection = {
                      id = cfg.interfaceName;
                      type = "wireguard";
                      interface-name = cfg.interfaceName;
                      autoconnect = false;
                    };
                    wireguard.private-key = "$WG_PRIVATE_KEY";
                    "wireguard-peer.$WG_SERVER_PUBLIC_KEY" = {
                      endpoint = "$WG_ENDPOINT";
                      allowed-ips = "0.0.0.0/0;::/0;";
                      persistent-keepalive = 25;
                    };
                    ipv4 = {
                      method = "manual";
                      address1 = "${networkIps.${hostName}}/32";
                      dns = "${networkIps.${cfg.serverHostName}};";
                      dns-search = "~;"; # Route all DNS queries through the tunnel
                    };
                    ipv6.method = "disabled";
                  };
                };
              };
            })
          ]
        );
      }
    )
    # On every host, beelink being the server
    {
      modules.nixos.home-vpn = {
        enable = true;
        serverHostName = "beelink";
      };
    }
  ];
}
