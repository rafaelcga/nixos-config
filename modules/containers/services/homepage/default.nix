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

      # Service groups of `serviceData` entries; Network also gets Caddy (with a widget)
      groups = {
        Library = [
          "radarr"
          "sonarr"
          "bazarr"
          "unmanic"
          "soulsync"
        ];
        Downloads = [
          "prowlarr"
          "trawl"
          "qbittorrent"
          "slskd"
          "cobalt"
        ];
        Streaming = [
          "jellyfin"
          "navidrome"
        ];
        Network = [
          "adguard"
          "ddns-updater"
          "ntfy"
        ];
        Apps = [
          "trilium"
          "firefly-iii"
          "firefly-iii-importer"
          "vert"
        ];
      };
      extraWidgetCards.Network = lib.optional caddy.enable "caddy";

      hasWidget = name: serviceData.${name}.widgetFields != [ ];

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

      # Enabled ones (an empty `{}` entry would crash Homepage), widget cards first, else
      # in the given order. Equal heights stretch each row to its tallest card
      groupMembers =
        group:
        let
          enabled = lib.filter (name: cfg_containers.${serviceData.${name}.container}.enable) groups.${group};
          byWidget = lib.partition hasWidget enabled;
        in
        byWidget.right ++ byWidget.wrong;

      # One row per kind of card: as many columns as widget cards (up to 4), so plain
      # cards aren't stretched next to widget ones
      groupColumns =
        group:
        let
          members = groupMembers group;
          extra = lib.length (extraWidgetCards.${group} or [ ]);
          widgets = extra + lib.count hasWidget members;
          total = extra + lib.length members;
        in
        if widgets == 0 || widgets == total then 4 else lib.min 4 widgets;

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

                # A list keeps group order (attrsets sort keys); first tab is the default
                layout =
                  let
                    mkLayout = tab: name: icon: columns: {
                      ${name} = {
                        inherit tab icon columns;
                        style = "row";
                      };
                    };
                  in
                  [
                    (mkLayout "Media" "Library" "mdi-multimedia" (groupColumns "Library"))
                    (mkLayout "Media" "Downloads" "mdi-download" (groupColumns "Downloads"))
                    (mkLayout "Media" "Streaming" "mdi-broadcast" (groupColumns "Streaming"))
                    (mkLayout "Media" "Release Calendar" "mdi-calendar" 1)
                    (mkLayout "Home" "Network" "mdi-router-network-wireless" (groupColumns "Network"))
                    (mkLayout "Home" "Apps" "mdi-apps" (groupColumns "Apps"))
                  ];
              };

              services =
                let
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

                  # A list keeps the order (attrsets would sort by name)
                  mkGroup = group: map (name: mkService name serviceData.${name}) (groupMembers group);
                in
                [
                  {
                    "Library" = mkGroup "Library";
                  }
                  {
                    "Downloads" = mkGroup "Downloads";
                  }
                  {
                    "Streaming" = mkGroup "Streaming";
                  }
                ]
                ++ lib.optional cfg_containers.servarr.enable {
                  "Release Calendar" = [
                    {
                      "" = {
                        widget = {
                          type = "calendar";
                          firstDayInWeek = "monday";
                          view = "monthly";
                          maxEvents = 10;
                          showTime = true;
                          integrations =
                            let
                              template = service: {
                                type = service;
                                service_group = "Library";
                                service_name = localLib.capitalizeFirst service;
                                params = {
                                  unmonitored = false;
                                };
                              };
                            in
                            lib.map template [
                              "radarr"
                              "sonarr"
                            ];
                        };
                      };
                    }
                  ];
                }
                ++ [
                  {
                    "Network" =
                      lib.optional caddy.enable {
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
                      }
                      ++ mkGroup "Network";
                  }
                  {
                    "Apps" = mkGroup "Apps";
                  }
                ];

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

            # Next.js can ignore SIGTERM; killing just it beats the host SIGKILLing the
            # whole container at 90 s, which leaves a mount behind that fails the restart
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
