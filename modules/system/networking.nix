{
  flake.modules.nixos.networking =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      userName = config.modules.nixos.user.name;
      cfg = config.modules.nixos.networking;
    in
    {
      options.modules.nixos.networking = {
        staticIp = lib.mkOption {
          type = lib.types.nullOr lib.types.str;
          default = null;
          description = "Static IPv4 address for the system";
        };

        defaultInterface = lib.mkOption {
          type = lib.types.str;
          default = "wlan0";
          description = "Default network interface";
        };

        defaultGateway = lib.mkOption {
          type = lib.types.str;
          default = "192.168.1.1";
          description = "Default gateway for the default network interface";
        };

        lanSubnet = lib.mkOption {
          type = lib.types.str;
          default = "192.168.1.0/24";
          description = "IPv4 subnet of the LAN on the default interface (allowed to SSH in)";
        };
      };

      config = lib.mkMerge [
        {
          networking = {
            networkmanager = {
              enable = true;
              dns = "systemd-resolved";
              wifi.backend = "iwd";
              plugins = with pkgs; [ networkmanager-openvpn ];
            };

            wireless.iwd = {
              enable = true;
              settings = {
                Network = {
                  EnableIPv6 = true;
                };
                Settings = {
                  AutoConnect = true;
                };
              };
            };

            firewall = {
              enable = true;
              # SSH only from the IPv4 LAN and the home VPN: never over global
              # IPv6, nor from the container bridge (`openssh.openFirewall` is off)
              extraInputRules =
                let
                  inherit (config.modules.nixos) home-vpn;
                  ports = lib.concatMapStringsSep ", " toString config.services.openssh.ports;
                in
                ''
                  iifname "${cfg.defaultInterface}" ip saddr ${cfg.lanSubnet} tcp dport { ${ports} } accept
                ''
                + lib.optionalString home-vpn.enable ''
                  iifname "${home-vpn.interfaceName}" ip saddr ${home-vpn.network.subnet} tcp dport { ${ports} } accept
                '';
            };
            nftables.enable = true;
          };

          services = {
            resolved = {
              enable = true;
              settings.Resolve = {
                DNSSEC = "allow-downgrade";
                Domains = [ "~." ];
                # Quad9 as fallback
                FallbackDNS = [
                  "9.9.9.9"
                  "149.112.112.112"
                  "2620:fe::fe"
                  "2620:fe::9"
                ];
              };
            };

            openssh = {
              enable = true;
              # Opened only to the LAN and the home VPN (see `extraInputRules`)
              openFirewall = false;
              settings.PermitRootLogin = "no";
            };

            fail2ban = {
              enable = true;
              maxretry = 5;
              bantime = "24h";
              bantime-increment = {
                enable = true;
                maxtime = "168h";
              };
              # Containers (172.16.0.0/12) are deliberately not ignored: a
              # compromised one must not get unlimited password attempts
              ignoreIP = [
                config.modules.nixos.home-vpn.network.subnet
                "192.168.0.0/16"
              ];
            };
          };

          systemd.network = {
            enable = true;
            # NetworkManager-wait-online ignores links it doesn't manage (the static one)
            wait-online.enable = !config.networking.networkmanager.enable || cfg.staticIp != null;
          };

          users.users.${userName}.extraGroups = [ "networkmanager" ];

          # BBR (paced by fq): higher throughput on lossy/long paths (uploads over WAN).
          # New network namespaces (containers) inherit the congestion control
          boot.kernelModules = [
            "tcp_bbr"
            "sch_fq"
          ];
          boot.kernel.sysctl = {
            "net.core.default_qdisc" = "fq";
            "net.ipv4.tcp_congestion_control" = "bbr";
            # Recovers from PMTU black holes (e.g. behind WireGuard tunnels)
            "net.ipv4.tcp_mtu_probing" = 1;
            # Idle keep-alive connections (HTTP/2, streams) keep their window
            "net.ipv4.tcp_slow_start_after_idle" = 0;
          };
        }
        (lib.mkIf (cfg.staticIp != null) {
          # networkd only: both managing it left NetworkManager holding stale IPv6
          # addresses and routes, duplicating networkd's
          networking.networkmanager.unmanaged = [ "interface-name:${cfg.defaultInterface}" ];

          systemd.network.networks."10-lan" = {
            matchConfig.Name = cfg.defaultInterface;
            networkConfig = {
              Address = "${cfg.staticIp}/24";
              Gateway = cfg.defaultGateway;
              DHCP = "ipv6";
              IPv6AcceptRA = "yes";
            };
            linkConfig.RequiredForOnline = "routable";
          };
        })
      ];
    };
}
