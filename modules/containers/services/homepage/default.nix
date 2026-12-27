{
  flake.modules.nixos.containers =
    {
      config,
      lib,
      ...
    }:
    let
      userName = config.modules.nixos.user.name;
      localLib = config.lib.local;
      cfg_containers = config.modules.nixos.containers.services;
      cfg = cfg_containers.homepage;
      inherit (config.modules.nixos) caddy home-vpn;
      inherit (config.modules.nixos.containers) bridge mediaDir;

      hostLocalIp = config.modules.nixos.networking.staticIp;
      caddyAdminUrl = "http://${bridge.ipv4.host}:${toString caddy.adminProxyPort}";
      serviceData = import ./_service-data.nix { inherit lib localLib; };

      needsSecret =
        data:
        let
          isEnabled = cfg_containers.${data.container}.enable;
          hasSecret = data.apiAuth != null;
        in
        isEnabled && hasSecret;

      getSecretName =
        service:
        let
          inherit (serviceData.${service}) container apiAuth;
          secretName = {
            key = "${container}/${service}";
            password = "passwords/services";
          };
        in
        secretName.${apiAuth};

      getEnvVarName =
        service:
        let
          inherit (serviceData.${service}) apiAuth;
          suffix = {
            key = "API_KEY";
            password = "PASSWORD";
          };
        in
        "HOMEPAGE_VAR_${lib.toUpper service}_${suffix.${apiAuth}}";

      lanUrl =
        service: data:
        "http://${hostLocalIp}:${toString cfg_containers.${data.container}.hostPorts.${service}}"
        + data.extraUrlPath;

      # Subdomain of the Caddy vhost proxying the service, if any
      caddySubdomain =
        service: data:
        let
          vhosts = lib.filterAttrs (
            _: vhost: vhost.service == service
          ) cfg_containers.${data.container}.caddy;
        in
        if caddy.enable && vhosts != { } then lib.head (lib.attrNames vhosts) else null;

      # Called with the LAN URL of each Caddy subdomain
      customJS =
        let
          lanUrls = lib.concatMapAttrs (
            service: data:
            let
              subdomain = caddySubdomain service data;
            in
            lib.optionalAttrs (cfg_containers.${data.container}.enable && subdomain != null) {
              ${subdomain} = lanUrl service data;
            }
          ) serviceData;
          args = {
            inherit lanUrls;
            portSuffix = caddy.externalPortSuffix;
          };
          # An arrow function; Prettier ends the expression statement with `;`
          script = lib.removeSuffix ";" (lib.trim (builtins.readFile ./_caddy-fallback.js));
        in
        lib.optionalString (lanUrls != { }) "(${script})(${builtins.toJSON args});";

      mkService =
        service: data:
        let
          containerConfig = cfg_containers.${data.container};
          containerPort = toString containerConfig.containerPorts.${service};
          subdomain = caddySubdomain service data;

          serviceUrl = "${data.protocol}://${containerConfig.address}:${containerPort}";
        in
        {
          "${data.displayName}" = {
            inherit (data) icon description;

            href =
              if subdomain != null then
                "https://${subdomain}.{{HOMEPAGE_VAR_DOMAIN}}${caddy.externalPortSuffix}${data.extraUrlPath}"
              else
                lanUrl service data;
            siteMonitor = lib.mkIf (data.protocol == "http") serviceUrl;

            widget =
              let
                authConfig = lib.optionalAttrs (data.apiAuth != null) {
                  "${data.apiAuth}" = "{{" + (getEnvVarName service) + "}}";
                  username = lib.mkIf (data.apiAuth == "password") userName;
                };
              in
              lib.mkIf (data.widgetFields != [ ]) (
                lib.mkMerge [
                  {
                    inherit (data) type;
                    url = serviceUrl;
                    fields = data.widgetFields;
                  }
                  authConfig
                  data.extraConfig
                ]
              );
          };
        };

      # Only enabled ones: an empty `{}` entry would crash Homepage
      mkCards =
        names:
        map (name: mkService name serviceData.${name}) (
          lib.filter (name: cfg_containers.${serviceData.${name}.container}.enable) names
        );

      caddyCard = {
        "Caddy" = {
          icon = "caddy.svg";
          description = "Web server with automatic HTTPS";
          # The host can't reach its own public IP (no NAT hairpin), so check over the bridge
          siteMonitor = "${caddyAdminUrl}/reverse_proxy/upstreams";
          widget = {
            type = "caddy";
            url = caddyAdminUrl;
          };
        };
      };

      calendarCard = {
        "" = {
          widget = {
            type = "calendar";
            firstDayInWeek = "monday";
            view = "monthly";
            maxEvents = 10;
            showTime = true;
            integrations =
              map
                (service: {
                  type = service;
                  service_group = "Library";
                  service_name = localLib.capitalizeFirst service;
                  params.unmonitored = false;
                })
                [
                  "radarr"
                  "sonarr"
                ];
          };
        };
      };

      # In display order; the first tab is the default. Without a `tab`, a group shows on all of them
      groups = lib.filter (group: group.cards != [ ]) [
        {
          name = "Apps";
          icon = "mdi-apps";
          columns = 3;
          cards = mkCards [
            "jellyfin"
            "navidrome"
            "trilium"
            "sure"
            "cobalt"
            "vert"
          ];
        }
        {
          name = "Library";
          tab = "Media";
          icon = "mdi-multimedia";
          columns = 3;
          cards = mkCards [
            "radarr"
            "sonarr"
            "soulsync"
          ];
        }
        {
          name = "Downloads";
          tab = "Media";
          icon = "mdi-download";
          columns = 4;
          cards = mkCards [
            "qbittorrent"
            "slskd"
            "prowlarr"
            "trawl"
          ];
        }
        {
          name = "Post-processing";
          tab = "Media";
          icon = "mdi-auto-fix";
          columns = 2;
          cards = mkCards [
            "unmanic"
            "bazarr"
          ];
        }
        {
          name = "Release Calendar";
          tab = "Media";
          icon = "mdi-calendar";
          columns = 1;
          cards = lib.optional cfg_containers.servarr.enable calendarCard;
        }
        {
          name = "Network";
          tab = "System";
          icon = "mdi-router-network-wireless";
          columns = 4;
          cards =
            lib.optional caddy.enable caddyCard
            ++ mkCards [
              "adguard"
              "ddns-updater"
              "ntfy"
            ];
        }
      ];

      # Layout tweaks (theme: external/catppuccin/homepage.nix)
      customCSS = ''
        /* Center the header widgets; the right-aligned slot is empty unless
           search, weather or datetime widgets are added */
        #widgets-wrap {
          justify-content: center;
        }

        #information-widgets-right:empty {
          display: none;
        }

        /* Phones: center wrapped resource stats and their labels */
        @media (max-width: 639px) {
          #widgets-wrap > .widget-container > .flex-row {
            justify-content: center;
          }

          .information-widget-resource {
            margin: 0 0.375rem;
          }

          #widgets-wrap > .widget-container > .ml-6 {
            margin-left: 0;
          }

          /* Logo sits alone on its line; drop the spacing meant for the stats */
          .information-widget-logo > .mr-3 {
            margin-right: 0;
          }
        }

        /* Wrap widget fields onto a new line instead of clipping them */
        .service-container {
          flex-wrap: wrap;
        }

        .service-block {
          flex: 1 1 auto;
        }
      '';
    in
    lib.mkMerge [
      {
        modules.nixos.containers.services.homepage = {
          uid = 1;
          containerPort = 8082;
          dataDir = "/etc/homepage-dashboard";
          # Disk usage widget
          userMounts."/media" = {
            hostPath = mediaDir;
            isReadOnly = true;
          };

          secrets = lib.concatMapAttrs (
            service: data:
            lib.optionalAttrs (needsSecret data) {
              ${getSecretName service} = { };
            }
          ) serviceData;

          templates."homepage-env".content =
            let
              mkEnvVar =
                service: data:
                lib.optionalString (needsSecret data) ''
                  ${getEnvVarName service}=${config.sops.placeholder.${getSecretName service}}
                '';
              allowedHosts = [
                hostLocalIp
              ]
              ++ lib.optionals home-vpn.enable [
                (localLib.addToLastOctet home-vpn.network.address 1) # Wireguard VPN server IP
              ];
            in
            lib.concatStringsSep "\n" (
              lib.mapAttrsToList mkEnvVar serviceData
              ++ [
                "HOMEPAGE_ALLOWED_HOSTS=${
                  lib.concatMapStringsSep "," (host: "${host}:${toString cfg.hostPort}") allowedHosts
                }"
              ]
              ++ lib.optionals caddy.enable [
                "HOMEPAGE_VAR_DOMAIN=${config.sops.placeholder."web_domain"}"
              ]
            );
        };
      }
      (lib.mkIf cfg.enable {
        networking.firewall.interfaces."${bridge.name}" = {
          allowedTCPPorts = lib.optionals caddy.enable [ caddy.adminProxyPort ];
        };

        # Expose only the widget's read-only endpoint of the loopback admin API to bridge
        services.caddy.virtualHosts.${caddyAdminUrl} = lib.mkIf caddy.enable {
          logFormat = "output discard";
          extraConfig = ''
            @denied not remote_ip ${bridge.ipv4.cidr}
            abort @denied

            @upstreams {
              # HEAD from the site monitor: the admin API answers 405, so Homepage retries with GET
              method GET HEAD
              path /reverse_proxy/upstreams
            }
            handle @upstreams {
              reverse_proxy 127.0.0.1:${toString caddy.adminPort} {
                # The admin API rejects requests whose Host is not loopback
                header_up Host 127.0.0.1:${toString caddy.adminPort}
              }
            }

            respond 403
          '';
        };

        containers.homepage = {
          config = {
            services.homepage-dashboard = {
              enable = true;

              listenPort = cfg.containerPort;
              environmentFiles = [ config.sops.templates."homepage-env".path ];
              inherit customCSS customJS;

              settings = {
                title = "${config.networking.hostName}/Homepage";
                iconStyle = "gradient";
                headerStyle = "boxed";
                useEqualHeights = true;
                disableCollapse = true;
                hideVersion = true;
                disableUpdateCheck = true;
                statusStyle = "dot";

                # Lists keep the order: attrsets would sort by name
                layout = map (group: {
                  ${group.name} = {
                    style = "row";
                  }
                  // removeAttrs group [
                    "name"
                    "cards"
                  ];
                }) groups;
              };

              services = map (group: { ${group.name} = group.cards; }) groups;

              # The logo comes first (external/catppuccin/homepage.nix)
              widgets = [
                {
                  resources = {
                    label = "System";
                    cpu = true;
                    memory = true;
                    cputemp = true;
                    tempmax = 100;
                    units = "metric";
                  };
                }
                {
                  resources = {
                    label = "Storage";
                    disk = [ "/" ] ++ lib.unique (lib.attrNames cfg.userMounts);
                  };
                }
              ];
            };

            # Next.js can ignore SIGTERM; the host SIGKILLing the whole container at 90 s would
            # leave a mount behind that fails the restart
            systemd.services.homepage-dashboard.serviceConfig.TimeoutStopSec = "10s";

            systemd.tmpfiles.settings = {
              "10-homepage-cache-symlink" = {
                "${cfg.dataDir}/cache".L = {
                  argument = "/var/cache/homepage-dashboard";
                };
              };
            };
          };
        };
      })
    ];
}
