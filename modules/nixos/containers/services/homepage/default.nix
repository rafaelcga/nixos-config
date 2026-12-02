{
  inputs,
  config,
  lib,
  pkgs,
  userName,
  ...
}:
let
  cfg_containers = config.modules.nixos.containers.services;
  cfg = cfg_containers.homepage;
  inherit (config.modules.nixos) caddy home-vpn;
  inherit (config.modules.nixos.containers) bridge;

  utils = import "${inputs.self}/lib/utils.nix" { inherit lib; };

  hostLocalIp = config.modules.nixos.networking.staticIp;
  serviceData = import ./service-data.nix { inherit inputs lib; };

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

  homepageLogoPath = "/icons/nix-pastel.svg";
in
lib.mkMerge [
  {
    modules.nixos.containers.services.homepage = {
      uid = 1;
      containerPort = 8082;
      dataDir = "/etc/homepage-dashboard";
    };
  }
  (lib.mkIf cfg.enable {
    sops = {
      # Restart the consumer when a rotated secret changes
      templates."homepage-env".restartUnits = [ "container@homepage.service" ];
      secrets =
        let
          mkSecret =
            service: data:
            lib.optionalAttrs (needsSecret data) {
              "${getSecretName service}" = { };
            };
        in
        lib.mkMerge [
          (lib.concatMapAttrs mkSecret serviceData)
          { "web_domain".sopsFile = config.modules.nixos.sops-nix.commonSopsFile; }
        ];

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
            (utils.addToLastOctet home-vpn.network.address 1) # Wireguard VPN server IP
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

    # The admin API only listens on loopback. Expose to the container bridge
    # just the read-only endpoint the Caddy widget needs
    services.caddy.virtualHosts."http://${bridge.ipv4.host}:${toString caddy.adminProxyPort}" =
      lib.mkIf caddy.enable
        {
          logFormat = "output discard";
          extraConfig = ''
            @denied not remote_ip ${bridge.ipv4.address}/${toString bridge.ipv4.mask}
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
          # The host's pkgs, which carry overlays/homepage-dashboard.nix (adds the logo).
          # The container evaluates its own pkgs without host overlays, so the
          # default package here would be missing the logo.
          package = pkgs.homepage-dashboard;

          listenPort = cfg.containerPort;
          openFirewall = true;
          environmentFiles = [ config.sops.templates."homepage-env".path ];

          settings = {
            title = "${config.networking.hostName}/Homepage";
            color = "gray";
            iconStyle = "theme";
            headerStyle = "boxed";
            useEqualHeights = true;
            disableCollapse = true;
            hideVersion = true;
            disableUpdateCheck = true;
            statusStyle = "dot";

            layout = {
              "Media Management" = {
                style = "column";
                icon = "mdi-multimedia";
              };
              "Media Streaming" = {
                style = "column";
                icon = "mdi-broadcast";
              };
              "Cloud Services" = {
                style = "column";
                icon = "mdi-cloud";
              };
              "Home Network" = {
                style = "column";
                icon = "mdi-router-network-wireless";
              };
              "Game Servers" = {
                style = "column";
                icon = "mdi-controller";
              };
              "Release Calendar" = {
                style = "column";
                icon = "mdi-calendar";
              };
            };
          };

          services =
            let
              mkService =
                service: data:
                let
                  containerConfig = cfg_containers.${data.container};
                  hostPort = toString containerConfig.hostPorts.${service};
                  containerPort = toString containerConfig.containerPorts.${service};

                  serviceUrl =
                    if containerConfig.engine == "oci" then
                      "${data.protocol}://${bridge.ipv4.host}:${hostPort}"
                    else
                      "${data.protocol}://${containerConfig.address}:${containerPort}";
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

              mkGroup =
                serviceNames:
                let
                  groupServices = lib.filterAttrs (name: _: lib.elem name serviceNames) serviceData;
                in
                lib.mapAttrsToList mkService groupServices;
            in
            [
              {
                "Media Management" = mkGroup [
                  "lidarr"
                  "radarr"
                  "sonarr"
                  "prowlarr"
                  "bazarr"
                  "qbittorrent"
                  "unmanic"
                  "trawl"
                ];
              }
              {
                "Media Streaming" = mkGroup [
                  "jellyfin"
                ];
              }
              {
                "Cloud Services" = mkGroup [
                  "trilium"
                  "firefly-iii"
                ];
              }
              {
                "Home Network" = [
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
                ]);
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
                              service_group = "Media Management";
                              service_name = utils.capitalizeFirst service;
                              params = {
                                unmonitored = false;
                              };
                            };
                          in
                          lib.map template [
                            "lidarr"
                            "radarr"
                            "sonarr"
                          ];
                      };
                    };
                  }
                ];
              }
            ];

          widgets = [
            {
              logo = {
                icon = homepageLogoPath;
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
