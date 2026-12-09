{
  config,
  lib,
  pkgs,
  userName,
  localLib,
  ...
}:
let
  cfg_containers = config.modules.nixos.containers.services;
  cfg = cfg_containers.homepage;
  inherit (config.modules.nixos) caddy home-vpn;
  inherit (config.modules.nixos.containers) bridge mediaDir;

  hostLocalIp = config.modules.nixos.networking.staticIp;
  serviceData = import ./service-data.nix { inherit lib localLib; };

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

  # Catppuccin: the official userstyle over Homepage's 50-900 theme shades mapped to
  # the flavor (covering what it leaves out, and light flavors: it styles dark only)
  theme = rec {
    inherit (config.modules.nixos.catppuccin) flavor accent;
    userstyle = "${
      pkgs.local.catppuccin-userstyles.override {
        styles = [ "homepage" ];
        inherit flavor accent;
      }
    }/share/catppuccin-userstyles/homepage.css";
    palette = (lib.importJSON "${config.catppuccin.sources.palette}/palette.json").${flavor};
    rgb =
      name:
      lib.concatMapStringsSep " " toString (lib.attrVals [ "r" "g" "b" ] palette.colors.${name}.rgb);
    # Light to dark; the dark theme uses 800 as background, the light one 50
    shades =
      if palette.dark then
        [
          "text"
          "subtext1"
          "subtext0"
          "overlay2"
          "overlay1"
          "surface2"
          "surface1"
          "surface0"
          "base"
          "crust"
        ]
      else
        [
          "base"
          "mantle"
          "crust"
          "surface1"
          "overlay0"
          "overlay2"
          "subtext0"
          "subtext1"
          "text"
          "text"
        ];
    css = ''
      /* Doubled class outranks the built-in .theme-gray */
      .theme-gray.theme-gray {
      ${
        lib.concatStrings (
          lib.zipListsWith (step: name: "  --color-${toString step}: ${rgb name};\n") (
            [ 50 ] ++ lib.genList (i: (i + 1) * 100) 9
          ) shades
        )
      }  /* Group icons (iconStyle = gradient) */
        --color-logo-start: ${rgb accent};
        --color-logo-stop: ${rgb accent};
      }

      [role="tab"][aria-selected="true"] {
        color: rgb(${rgb accent});
      }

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
  };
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
    };
  }
  (lib.mkIf cfg.enable {
    sops = {
      # Restart the consumer when a rotated secret changes
      templates."homepage-env".restartUnits = [ cfg.unitName ];
      secrets =
        let
          mkSecret =
            service: data:
            lib.optionalAttrs (needsSecret data) {
              "${getSecretName service}" = { };
            };
        in
        lib.concatMapAttrs mkSecret serviceData;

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

    networking.firewall.interfaces."${bridge.name}" = {
      allowedTCPPorts = lib.optionals caddy.enable [ caddy.adminProxyPort ];
    };

    # Expose only the widget's read-only endpoint of the loopback admin API to bridge
    services.caddy.virtualHosts."http://${bridge.ipv4.host}:${toString caddy.adminProxyPort}" =
      lib.mkIf caddy.enable
        {
          logFormat = "output discard";
          extraConfig = ''
            @denied not remote_ip ${bridge.ipv4.cidr}
            abort @denied

            @upstreams {
              method GET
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
      bindMounts = {
        "${config.sops.templates."homepage-env".path}" = {
          isReadOnly = true;
        };
      };

      config = {
        services.homepage-dashboard = {
          enable = true;
          # Host pkgs: the container's lack overlays/homepage-dashboard.nix (logo)
          package = pkgs.homepage-dashboard;

          listenPort = cfg.containerPort;
          openFirewall = true;
          environmentFiles = [ config.sops.templates."homepage-env".path ];

          settings = {
            title = "${config.networking.hostName}/Homepage";
            theme = if theme.palette.dark then "dark" else "light";
            color = "gray"; # Recolored by theme.css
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
                (mkLayout "Media" "Library" "mdi-multimedia" 4)
                (mkLayout "Media" "Downloads" "mdi-download" 4)
                (mkLayout "Media" "Streaming" "mdi-broadcast" 4)
                (mkLayout "Media" "Release Calendar" "mdi-calendar" 1)
                (mkLayout "Home" "Network" "mdi-router-network-wireless" 4)
                (mkLayout "Home" "Apps" "mdi-apps" 4)
              ];
          };

          services =
            let
              mkService =
                service: data:
                let
                  containerConfig = cfg_containers.${data.container};
                  hostPort = toString containerConfig.hostPorts.${service};
                  containerPort = toString containerConfig.containerPorts.${service};

                  serviceUrl = "${data.protocol}://${containerConfig.address}:${containerPort}";
                in
                {
                  "${data.displayName}" = lib.mkIf containerConfig.enable {
                    inherit (data) icon description;

                    href = "http://${hostLocalIp}:${hostPort}" + data.extraUrlPath;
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

              # Keep the given order (attrsets would sort by name)
              mkGroup = map (name: mkService name serviceData.${name});
            in
            [
              {
                "Library" = mkGroup [
                  "radarr"
                  "sonarr"
                  "bazarr"
                  "unmanic"
                ];
              }
              {
                "Downloads" = mkGroup [
                  "prowlarr"
                  "qbittorrent"
                  "slskd"
                  "deemix"
                ];
              }
              {
                "Streaming" = mkGroup [
                  "jellyfin"
                  "navidrome"
                  "aurral"
                ];
              }
              {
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
              {
                "Network" = [
                  (lib.optionalAttrs caddy.enable {
                    "Caddy" = {
                      icon = "caddy.svg";
                      description = "Web server with automatic HTTPS";
                      siteMonitor = "https://health.{{HOMEPAGE_VAR_DOMAIN}}";
                      widget = {
                        type = "caddy";
                        url = "http://${bridge.ipv4.host}:${toString caddy.adminProxyPort}";
                      };
                    };
                  })
                ]
                ++ (mkGroup [
                  "adguard"
                  "ddns-updater"
                  "ntfy"
                ]);
              }
              {
                "Apps" = mkGroup [
                  "trilium"
                  "firefly-iii"
                  "firefly-iii-importer"
                  "trawl"
                ];
              }
            ];

          widgets = [
            {
              logo = {
                icon = pkgs.homepage-dashboard.logoPath;
              };
            }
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

        # `customCSS` only takes a string: concatenate the userstyle (a build output) instead
        environment.etc."homepage-dashboard/custom.css".source = lib.mkForce (
          pkgs.concatText "homepage-custom.css" [
            theme.userstyle
            (pkgs.writeText "homepage-theme.css" theme.css)
          ]
        );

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
]
