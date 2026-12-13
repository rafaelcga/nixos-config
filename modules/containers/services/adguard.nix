{
  flake.modules.nixos.containers =
    {
      config,
      lib,
      ...
    }:
    let
      userName = config.modules.nixos.user.name;
      cfg = config.modules.nixos.containers.services.adguard;
      bootstrapDns = [
        "9.9.9.9"
        "149.112.112.112"
        "2620:fe::fe"
        "2620:fe::9"
      ];

      dnsPort = 53;
      dnsServers = [ cfg.address ] ++ bootstrapDns;

      # Other containers resolving through AdGuard instead of public DNS over plain port 53,
      # which can drop out for minutes. Not the VPN nor VPN'd ones: lookups would leak
      cfg_containers = config.modules.nixos.containers.services;
      usingAdguard =
        engine:
        lib.filterAttrs (
          name: containerConfig:
          name != cfg.name
          && name != cfg_containers.proton-vpn.name
          && containerConfig.enable
          && !containerConfig.behindVpn
          && containerConfig.engine == engine
        ) cfg_containers;

      # Replaced at service start with the bcrypt hash from sops
      passwordSecret = config.sops.secrets."passwords/services_bcrypt".path;
      passwordPlaceholder = "@ADGUARD_PASSWORD_HASH@";
    in
    lib.mkMerge [
      {
        modules.nixos.containers.services.adguard = {
          uid = 2;
          containerPort = 3000;
          dataDir = "/var/lib/AdGuardHome";
          # Stopping it would take down DNS for the whole network during backups
          stopDuringBackup = false;
          sharedUserServices = [ "adguardhome" ];
          secrets."passwords/services_bcrypt" = {
            owner = "container";
            mount = true;
          };
        };
      }
      (lib.mkIf cfg.enable {
        networking.nameservers = dnsServers;

        services.resolved.settings.Resolve = {
          DNSSEC = lib.mkForce false;
          FallbackDNS = lib.mkForce dnsServers;
          DNSStubListener = lib.mkForce "no";
        };

        containers.adguard = {
          forwardPorts =
            let
              mkDnsPort = protocol: {
                hostPort = dnsPort;
                inherit protocol;
              };
            in
            lib.map mkDnsPort [
              "tcp"
              "udp"
            ];

          config = {
            networking.nameservers = [ "127.0.0.1" ];

            services.resolved.enable = lib.mkForce false;

            networking.firewall = rec {
              allowedTCPPorts = [ dnsPort ];
              allowedUDPPorts = allowedTCPPorts;
            };

            systemd.services.adguardhome = {
              # Runs after the module writes AdGuardHome.yaml. Never fatal: DNS must work
              # without the web UI login. No `sed -i`: its fchown() is killed by the seccomp
              # filter (~@privileged); write and rename instead
              preStart = lib.mkAfter ''
                config_file="$STATE_DIRECTORY/AdGuardHome.yaml"
                if hash="$(< "${passwordSecret}")" && [ -n "$hash" ] \
                  && sed "s|${passwordPlaceholder}|$hash|" "$config_file" > "$config_file.tmp" \
                  && mv "$config_file.tmp" "$config_file"; then
                  :
                else
                  rm -f "$config_file.tmp"
                  echo "WARNING: could not set the web UI password from ${passwordSecret}" >&2
                fi
              '';
            };

            services.adguardhome = {
              enable = true;
              allowDHCP = false;

              settings = {
                log.enabled = true;
                http.address = "0.0.0.0:${toString cfg.containerPort}";
                users = [
                  {
                    name = userName;
                    password = passwordPlaceholder;
                  }
                ];
                querylog = {
                  enabled = true;
                  interval = "24h";
                };
                statistics = {
                  enabled = true;
                  interval = "24h";
                };
                dns = {
                  allowed_clients = config.modules.nixos.containers.lanSubnets;
                  upstream_dns = [
                    "https://dns.quad9.net/dns-query"
                    "tls://dns.quad9.net"
                  ];
                  bootstrap_dns = bootstrapDns;
                  upstream_mode = "load_balance";
                  cache_optimistic = true;
                  cache_size = 16 * 1024 * 1024;
                  # Ask router for client device names
                  local_ptr_upstreams = [ config.modules.nixos.networking.defaultGateway ];
                  ratelimit = 0;
                  edns_client_subnet.enabled = false;
                  enable_dnssec = true;
                  blocking_mode = "default";
                };
                filtering.filters_update_interval = 12;
                filters = [
                  {
                    enabled = true;
                    url = "https://adguardteam.github.io/HostlistsRegistry/assets/filter_1.txt";
                    name = "AdGuard DNS filter";
                    id = 1;
                  }
                  {
                    enabled = true;
                    url = "https://adguardteam.github.io/HostlistsRegistry/assets/filter_47.txt";
                    name = "HaGeZi's Gambling Blocklist";
                    id = 1741636458;
                  }
                  {
                    enabled = true;
                    url = "https://adguardteam.github.io/HostlistsRegistry/assets/filter_51.txt";
                    name = "HaGeZi's Pro++ Blocklist";
                    id = 1741636459;
                  }
                  {
                    enabled = true;
                    url = "https://adguardteam.github.io/HostlistsRegistry/assets/filter_44.txt";
                    name = "HaGeZi's Threat Intelligence Feeds";
                    id = 1741636460;
                  }
                  {
                    enabled = true;
                    url = "https://adguardteam.github.io/HostlistsRegistry/assets/filter_12.txt";
                    name = "Dandelion Sprout's Anti-Malware List";
                    id = 1741743309;
                  }
                  {
                    enabled = true;
                    url = "https://adguardteam.github.io/HostlistsRegistry/assets/filter_50.txt";
                    name = "uBlock₀ filters – Badware risks";
                    id = 1741743310;
                  }
                  {
                    enabled = true;
                    url = "https://adguardteam.github.io/HostlistsRegistry/assets/filter_33.txt";
                    name = "Steven Black's List";
                    id = 1789578839;
                  }
                  {
                    enabled = true;
                    url = "https://adguardteam.github.io/HostlistsRegistry/assets/filter_59.txt";
                    name = "AdGuard DNS Popup Hosts filter";
                    id = 1789578840;
                  }
                ];
              };
            };
          };
        };
      })
      # Same servers as the host: AdGuard first, Quad9 if it's down
      (lib.mkIf cfg.enable {
        containers = lib.mapAttrs (_: _: {
          config.networking.nameservers = dnsServers;
        }) (usingAdguard "nspawn");

        virtualisation.oci-containers.containers = lib.mapAttrs (_: _: {
          extraOptions = map (server: "--dns=${server}") dnsServers;
        }) (usingAdguard "oci");
      })
    ];
}
