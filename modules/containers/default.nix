{ config, ... }:
let
  nixosModules = config.flake.modules.nixos;
in
{
  # Each container's options: ./options.nix
  flake.modules.nixos.containers =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      userName = config.modules.nixos.user.name;
      localLib = config.lib.local;
      cfg = config.modules.nixos.containers;
      user = config.users.users.${userName};

      # Owner of the containers' files: nspawn maps it 1:1, OCI through `ociHostId`
      containerUser = {
        inherit (cfg.user) uid group;
        isSystemUser = true;
      };

      enabledContainers = lib.filterAttrs (_: containerConfig: containerConfig.enable) cfg.services;
      withEngine =
        engine: lib.filterAttrs (_: containerConfig: containerConfig.engine == engine) enabledContainers;
      nspawnContainers = withEngine "nspawn";
      ociContainers = withEngine "oci";

      # Rootful podman: map `ociHostId` to the host's container user/group, and every other ID
      # into a private unprivileged range per container (above nspawn's identity-mapped ones)
      idMapBase = 268435456; # 2^28
      mkIdMap =
        flag: hostId: containerConfig:
        let
          id = containerConfig.ociHostId;
          base = idMapBase + containerConfig.uid * 65536;
          range =
            from: count:
            lib.optional (count > 0) "--${flag}=${toString from}:${toString (base + from)}:${toString count}";
        in
        range 0 id ++ [ "--${flag}=${toString id}:${toString hostId}:1" ] ++ range (id + 1) (65535 - id);

      # Podman doesn't publish ports on unmanaged networks: DNAT them like nspawn does
      ociPortForwards = lib.concatLists (
        lib.mapAttrsToList (
          _: containerConfig:
          map (
            mapping:
            "fib daddr type local tcp dport ${toString mapping.hostPort} dnat to ${containerConfig.address}:${toString mapping.containerPort}"
          ) containerConfig.portMappings
        ) ociContainers
      );

      userMountPaths = lib.unique (
        lib.concatMap (
          containerConfig: lib.mapAttrsToList (_: mount: mount.hostPath) containerConfig.userMounts
        ) (lib.attrValues enabledContainers)
      );
      # Shared with other containers, e.g. qBittorrent's downloads: create them up front, as
      # setfacl and podman (bind mount sources) fail on missing paths
      dataDirMountPaths = lib.filter (lib.hasPrefix "${cfg.dataDir}/") userMountPaths;

      # The containers' `secrets` and `templates`, as sops-nix ones restarting their users
      mkSopsFiles =
        kind:
        lib.mkMerge (
          lib.mapAttrsToList (
            _: containerConfig:
            lib.mapAttrs (
              _: file:
              {
                restartUnits = [ containerConfig.unitName ];
                owner = lib.mkIf (file.owner == "container") cfg.user.name;
              }
              // lib.optionalAttrs (file ? content) { inherit (file) content; }
            ) containerConfig.${kind}
          ) enabledContainers
        );
      # Mounted read-only at the same path
      sopsFilePaths =
        containerConfig:
        lib.mapAttrsToList (name: _: config.sops.secrets.${name}.path) (
          lib.filterAttrs (_: secret: secret.mount) containerConfig.secrets
        )
        ++ lib.mapAttrsToList (name: _: config.sops.templates.${name}.path) containerConfig.templates;

      subnetOpts =
        { config, ... }:
        {
          options = {
            address = lib.mkOption {
              type = lib.types.str;
              description = "IPv4 or IPv6 address of the subnet";
            };

            mask = lib.mkOption {
              type = lib.types.int;
              description = "Subnet mask in CIDR notation";
            };

            host = lib.mkOption {
              type = lib.types.str;
              default = localLib.addToAddress config.address 1;
              readOnly = true;
              internal = true;
              description = "Address of the host machine within the container bridge";
            };

            cidr = lib.mkOption {
              type = lib.types.str;
              default = "${config.address}/${toString config.mask}";
              readOnly = true;
              internal = true;
              description = "The subnet in CIDR notation";
            };
          };
        };

      bridgeOpts = {
        options = {
          name = lib.mkOption {
            type = lib.types.str;
            default = "br-containers";
            description = "Container network bridge interface name";
          };

          ipv4 = lib.mkOption {
            type = lib.types.submodule subnetOpts;
            default = {
              address = "172.22.0.0";
              mask = 24;
            };
            description = "IPv4 subnet configuration";
          };

          ipv6 = lib.mkOption {
            type = lib.types.submodule subnetOpts;
            # Random ULA prefix (RFC 4193): fc00::/8 is reserved, not for local use
            default = {
              address = "fde8:a774:9476::";
              mask = 64;
            };
            description = "IPv6 subnet configuration";
          };
        };
      };

      userOpts =
        { config, ... }:
        {
          options = {
            name = lib.mkOption {
              type = lib.types.str;
              default = "container";
              description = "User name for containers UID in host system";
            };

            user = lib.mkOption {
              type = lib.types.str;
              default = config.name;
              readOnly = true;
              internal = true;
              description = "Alias of `name`: `inherit (user) user group;` sets a service's owner";
            };

            uid = lib.mkOption {
              type = lib.types.int;
              default = 2000;
              description = "Container's main user account UID";
            };

            group = lib.mkOption {
              type = lib.types.str;
              default = user.group;
              readOnly = true;
              internal = true;
              description = "Container's main user account group";
            };
          };
        };
    in
    {
      options.modules.nixos.containers = {
        bridge = lib.mkOption {
          type = lib.types.submodule bridgeOpts;
          default = { };
          description = "Container bridge network configuration";
        };

        dataDir = lib.mkOption {
          type = lib.types.str;
          default = "/srv/containers";
          description = "Default host directory where container data will be saved";
        };

        cleanAge = lib.mkOption {
          type = lib.types.str;
          default = "7d";
          description = "Age after which unused files in the containers' `cleanDirs` are deleted";
        };

        mediaDir = lib.mkOption {
          type = lib.types.str;
          example = "/mnt/media";
          description = ''
            Host directory of the media library (Movies, Shows, Music), mounted by the
            containers that use it. No default: it depends on the host's disks
          '';
        };

        user = lib.mkOption {
          type = lib.types.submodule userOpts;
          default = { };
          description = "Container user configuration";
        };

        nspawnModules = lib.mkOption {
          type = lib.types.listOf lib.types.deferredModule;
          default = [ ];
          description = "NixOS modules every nspawn container imports (e.g. the host's Nix setup)";
        };

        lanSubnets = lib.mkOption {
          type = lib.types.listOf lib.types.str;
          default = [
            config.modules.nixos.home-vpn.network.subnet
            "172.16.0.0/12"
            "192.168.0.0/16"
            cfg.bridge.ipv6.cidr
          ];
          description = "Subnets considered local: allowed to query DNS and, IPv4 ones, bypassing the VPN";
        };

        ociNetworks = lib.mkOption {
          type = lib.types.attrsOf (
            lib.types.submodule {
              options = {
                gateway = lib.mkOption {
                  type = lib.types.str;
                  description = "IPv4 default gateway of the network's containers";
                };
                ipv6 = lib.mkOption {
                  type = lib.types.bool;
                  default = true;
                  description = "Whether containers get their IPv6 address, routed via the bridge host";
                };
              };
            }
          );
          default = { };
          internal = true;
          description = ''
            Podman networks on the container bridge, by name. Unmanaged: podman only plugs
            containers in (no bridge changes, NAT or port publishing), like nspawn
          '';
        };

        gpuDevices = lib.mkOption {
          type = lib.types.listOf lib.types.str;
          default = [
            "/dev/dri/card0"
            "/dev/dri/renderD128"
          ];
          description = "List of available GPU devices";
        };
      };

      config = lib.mkIf (enabledContainers != { }) {
        assertions =
          let
            findDuplicates =
              values: lib.unique (lib.filter (v: lib.count (other: other == v) values > 1) values);

            uids = lib.mapAttrsToList (_: containerConfig: containerConfig.uid) cfg.services;
            hostPorts = lib.concatMap (
              containerConfig: lib.filter (port: port != null) (lib.attrValues containerConfig.hostPorts)
            ) (lib.attrValues enabledContainers);
            withoutImage = lib.attrNames (
              lib.filterAttrs (_: containerConfig: containerConfig.image == null) ociContainers
            );
            withoutNetwork = lib.attrNames (
              lib.filterAttrs (
                _: containerConfig: !(cfg.ociNetworks ? ${containerConfig.ociNetwork})
              ) ociContainers
            );
            noneOf = problem: offenders: {
              assertion = offenders == [ ];
              message = "modules.nixos.containers: ${problem}: ${toString offenders}";
            };
          in
          [
            # Container IPs are derived from `uid`, so a duplicate would silently collide
            (noneOf "duplicate container uids" (findDuplicates uids))
            # Would fail at runtime: the DNAT rules would shadow each other
            (noneOf "duplicate host ports" (findDuplicates hostPorts))
            (noneOf "OCI containers without an `image`" withoutImage)
            (noneOf "OCI containers on an undefined `ociNetworks` network" withoutNetwork)
          ];

        modules.nixos.notify.onFailure =
          lib.mapAttrsToList (_: containerConfig: containerConfig.serviceName) enabledContainers
          ++ lib.optional (ociContainers != { }) "podman-update-images"
          ++ lib.optional (userMountPaths != [ ]) "setfacl-user-mounts";

        modules.nixos.caddy.virtualHosts = lib.mkIf config.modules.nixos.caddy.enable (
          lib.concatMapAttrs (
            _: containerConfig:
            lib.mapAttrs (
              _: vhost:
              removeAttrs vhost [ "service" ]
              // {
                originHost = containerConfig.address;
                originPort = containerConfig.containerPorts.${vhost.service};
              }
            ) containerConfig.caddy
          ) enabledContainers
        );

        modules.nixos.containers.ociNetworks.containers = lib.mkIf (ociContainers != { }) {
          gateway = cfg.bridge.ipv4.host;
        };

        environment.etc = lib.mapAttrs' (
          name: network:
          lib.nameValuePair "containers/networks/${name}.json" {
            text = builtins.toJSON {
              inherit name;
              id = builtins.hashString "sha256" name;
              driver = "bridge";
              network_interface = cfg.bridge.name;
              created = "1970-01-01T00:00:00Z";
              subnets = [
                {
                  subnet = cfg.bridge.ipv4.cidr;
                  inherit (network) gateway;
                }
              ]
              ++ lib.optional network.ipv6 {
                subnet = cfg.bridge.ipv6.cidr;
                gateway = cfg.bridge.ipv6.host;
              };
              ipv6_enabled = network.ipv6;
              internal = false;
              dns_enabled = false;
              options.mode = "unmanaged";
              # Addresses are always given (`--ip`): never allocated over nspawn containers'
              ipam_options.driver = "host-local";
            };
          }
        ) cfg.ociNetworks;

        boot.enableContainers = true;
        virtualisation = {
          containers.enable = true;
          podman = {
            enable = true;
            autoPrune = {
              enable = true;
              flags = [ "--all" ];
            };
          };
          oci-containers.backend = "podman";
        };

        networking = {
          nat = {
            enable = true;
            enableIPv6 = true;
            externalInterface = config.modules.nixos.networking.defaultInterface;
            internalInterfaces = [ cfg.bridge.name ];
          };

          # Prevent NetworkManager from managing container interfaces
          # https://nixos.org/manual/nixos/stable/#sec-container-networking
          networkmanager = lib.mkIf config.networking.networkmanager.enable {
            unmanaged = [
              "interface-name:ve-*"
              "interface-name:${cfg.bridge.name}"
            ];
          };

          # OCI host ports on any local address and interface, as `podman -p` did. Hairpin:
          # bridge clients get replies through the host rather than straight from the container
          nftables.tables.oci-ports = lib.mkIf (ociPortForwards != [ ]) {
            family = "ip";
            content = ''
              chain prerouting {
                type nat hook prerouting priority dstnat; policy accept;
                ${lib.concatStringsSep "\n  " ociPortForwards}
              }

              chain output {
                type nat hook output priority dstnat; policy accept;
                ${lib.concatMapStringsSep "\n  " (rule: "ip daddr != 127.0.0.0/8 ${rule}") ociPortForwards}
              }

              chain postrouting {
                type nat hook postrouting priority srcnat; policy accept;
                oifname "${cfg.bridge.name}" ct status dnat ip saddr ${cfg.bridge.ipv4.cidr} masquerade
              }
            '';
          };
        };

        users.users.${cfg.user.name} = containerUser;

        sops = {
          secrets = mkSopsFiles "secrets";
          templates = mkSopsFiles "templates";
        };

        systemd =
          let
            withUserMounts = lib.filterAttrs (
              _: containerConfig: containerConfig.userMounts != { }
            ) enabledContainers;
          in
          {
            network = {
              enable = lib.mkDefault true;
              netdevs."20-${cfg.bridge.name}" = {
                netdevConfig = {
                  Kind = "bridge";
                  Name = cfg.bridge.name;
                };
              };
              networks."30-${cfg.bridge.name}" = {
                matchConfig.Name = cfg.bridge.name;
                networkConfig = {
                  Address = "${cfg.bridge.ipv4.host}/${toString cfg.bridge.ipv4.mask}";
                  ConfigureWithoutCarrier = true;
                };
                addresses = [
                  {
                    Address = "${cfg.bridge.ipv6.host}/${toString cfg.bridge.ipv6.mask}";
                    DuplicateAddressDetection = "none";
                  }
                ];
                linkConfig.RequiredForOnline = "no";
              };
            };

            services = lib.mkMerge [
              # The only image updates (containers start with `pull = "missing"`): pull daily and
              # restart the containers whose image changed (`podman auto-update` would need
              # per-container labels)
              (lib.mkIf (ociContainers != { }) {
                "podman-update-images" = {
                  description = "Pull newer OCI images and restart their containers";
                  wants = [ "network-online.target" ];
                  after = [ "network-online.target" ];
                  serviceConfig = {
                    Type = "oneshot";
                    ExecStart = lib.getExe (
                      pkgs.writeShellApplication {
                        name = "podman-update-images";
                        runtimeInputs = [
                          config.virtualisation.podman.package
                          config.systemd.package
                        ];
                        text = ''
                          failed=0

                          update() {
                            local name="$1" image="$2" unit="$3"

                            local running latest
                            running="$(podman container inspect --format '{{.Image}}' "$name" 2>/dev/null || true)"
                            if ! podman pull --quiet "$image" >/dev/null; then
                              echo "$name: failed to pull $image" >&2
                              failed=1
                              return
                            fi
                            latest="$(podman image inspect --format '{{.Id}}' "$image")"

                            if [[ $running == "$latest" ]]; then
                              echo "$name: up to date"
                            else
                              echo "$name: new image, restarting"
                              systemctl try-restart "$unit" || failed=1
                            fi
                          }

                        ''
                        + lib.concatLines (
                          lib.mapAttrsToList (
                            name: containerConfig:
                            "update ${
                              lib.escapeShellArgs [
                                name
                                containerConfig.image
                                containerConfig.unitName
                              ]
                            }"
                          ) ociContainers
                        )
                        + ''
                          exit "$failed"
                        '';
                      }
                    );
                  };
                };
              })
              # Joined at start: re-create on network changes
              (lib.mapAttrs' (
                _: containerConfig:
                lib.nameValuePair containerConfig.serviceName {
                  restartTriggers = [
                    config.environment.etc."containers/networks/${containerConfig.ociNetwork}.json".source
                  ];
                }
              ) ociContainers)
              (lib.mkIf (withUserMounts != { }) {
                "setfacl-user-mounts" = rec {
                  description = "Set the current and default ACL to rwX for user mounts";
                  before = lib.mapAttrsToList (_: containerConfig: containerConfig.unitName) withUserMounts;
                  wantedBy = before;
                  serviceConfig = {
                    Type = "oneshot";
                    ExecStart = lib.getExe (
                      pkgs.writeShellApplication {
                        name = "setfacl-user-mounts";
                        runtimeInputs = with pkgs; [ acl ];
                        # One missing path (e.g. an unmounted disk) mustn't skip the rest
                        text = ''
                          failed=0
                          for path in ${lib.escapeShellArgs userMountPaths}; do
                            setfacl -m g::rwX,d:g::rwX "$path" || failed=1
                          done
                          exit "$failed"
                        '';
                      }
                    );
                  };
                };
              })
            ];

            tmpfiles.settings =
              let
                withDataDir = lib.filterAttrs (
                  _: containerConfig: containerConfig.dataDir != null
                ) enabledContainers;
                mkDir = mode: {
                  d = {
                    user = cfg.user.name;
                    inherit (cfg.user) group;
                    inherit mode;
                  };
                };
              in
              {
                "10-make-container-dirs" =
                  lib.mapAttrs' (name: _: lib.nameValuePair "${cfg.dataDir}/${name}" (mkDir "2755")) withDataDir
                  # Group-writable: written by several containers
                  // lib.genAttrs dataDirMountPaths (_: mkDir "2775");

                "20-clean-container-dirs" = lib.concatMapAttrs (
                  name: containerConfig:
                  lib.genAttrs
                    (map (path: "${cfg.dataDir}/${name}/${lib.removePrefix "/" path}") containerConfig.cleanDirs)
                    (_: {
                      e.age = cfg.cleanAge;
                    })
                ) withDataDir;
              };

            timers."podman-update-images" = lib.mkIf (ociContainers != { }) {
              wantedBy = [ "timers.target" ];
              timerConfig = {
                OnCalendar = "*-*-* 05:00:00";
                RandomizedDelaySec = "30m";
                Persistent = true;
              };
            };
          };

        containers =
          let
            mkNspawnConfig = name: containerConfig: {
              autoStart = true;
              privateNetwork = true;
              privateUsers = "identity";
              hostBridge = cfg.bridge.name;
              localAddress = "${containerConfig.address}/${toString cfg.bridge.ipv4.mask}";
              localAddress6 = "${containerConfig.address6}/${toString cfg.bridge.ipv6.mask}";

              forwardPorts = map (mapping: {
                inherit (mapping) hostPort containerPort;
              }) containerConfig.portMappings;

              allowedDevices = lib.mkIf containerConfig.gpuPassthrough (
                map (node: {
                  inherit node;
                  modifier = "rw";
                }) cfg.gpuDevices
              );

              bindMounts = lib.mkMerge [
                (lib.mkIf (containerConfig.dataDir != null) {
                  "${containerConfig.dataDir}" = {
                    hostPath = "${cfg.dataDir}/${name}";
                    isReadOnly = false;
                  };
                })
                (lib.mkIf containerConfig.gpuPassthrough (
                  lib.genAttrs cfg.gpuDevices (_: {
                    isReadOnly = false;
                  })
                ))
                containerConfig.userMounts
                (lib.genAttrs (sopsFilePaths containerConfig) (_: {
                  isReadOnly = true;
                }))
              ];

              config = lib.mkMerge [
                {
                  imports = cfg.nspawnModules;

                  # systemd-resolved, working around
                  # https://github.com/NixOS/nixpkgs/issues/162686
                  networking.useHostResolvConf = lib.mkForce false;
                  services.resolved.enable = true;

                  users.users.${cfg.user.name} = containerUser;

                  networking.firewall.allowedTCPPorts = lib.filter (port: port != null) (
                    lib.attrValues containerConfig.containerPorts
                  );

                  systemd.services = lib.genAttrs containerConfig.sharedUserServices (_: {
                    serviceConfig = {
                      DynamicUser = lib.mkForce false;
                      User = cfg.user.name;
                      Group = cfg.user.group;
                    };
                  });

                  system.stateVersion = config.system.stateVersion;

                  systemd.network = {
                    enable = true;
                    networks."10-bridge" = {
                      matchConfig.Name = "eth0";
                      networkConfig = {
                        Address = config.containers.${name}.localAddress;
                        Gateway = cfg.bridge.ipv4.host;
                        # Static routes only: a stray RA on the bridge mustn't add one
                        IPv6AcceptRA = false;
                      };
                      addresses = [
                        {
                          Address = config.containers.${name}.localAddress6;
                          DuplicateAddressDetection = "none";
                        }
                      ];
                      # IPv6 out through the host's NAT66 (removed for VPN'd containers)
                      routes = [ { Gateway = cfg.bridge.ipv6.host; } ];
                      linkConfig.RequiredForOnline = "routable";
                    };
                  };
                }
                (lib.mkIf containerConfig.gpuPassthrough {
                  imports = [ nixosModules.graphics ];

                  # hardware/graphics.nix adds this user to video/render; system/user.nix declares
                  # it on hosts
                  options.modules.nixos.user.name = lib.mkOption { type = lib.types.str; };

                  config = {
                    modules.nixos = {
                      user.name = cfg.user.name;
                      inherit (config.modules.nixos) graphics;
                    };
                    # Unfree GPU packages (Intel); the host allows them in flake/nixos.nix
                    nixpkgs.config.allowUnfree = true;
                  };
                })
              ];
            };
          in
          lib.mapAttrs mkNspawnConfig nspawnContainers;

        virtualisation.oci-containers.containers =
          let
            mkOciConfig = name: containerConfig: {
              inherit (containerConfig) image environment environmentFiles;

              # Updated by `podman-update-images`: no registry check on every (re)start
              pull = "missing";

              # Rootful, to join the bridge: files stay owned by the container user via the ID map
              extraOptions =
                let
                  inherit (containerConfig) ociHostId;
                  ipv6 = cfg.ociNetworks.${containerConfig.ociNetwork}.ipv6 or false;
                in
                [
                  "--network=${containerConfig.ociNetwork}"
                  "--ip=${containerConfig.address}"
                ]
                ++ lib.optional ipv6 "--ip6=${containerConfig.address6}"
                ++ mkIdMap "uidmap" cfg.user.uid containerConfig
                ++ mkIdMap "gidmap" config.users.groups.${cfg.user.group}.gid containerConfig
                ++ lib.optional (ociHostId != 0) "--user=${toString ociHostId}:${toString ociHostId}"
                ++ containerConfig.extraOptions;

              volumes =
                (lib.optionals (containerConfig.dataDir != null) [
                  "${cfg.dataDir}/${name}:${containerConfig.dataDir}"
                ])
                ++ (lib.mapAttrsToList (
                  mountPoint: mountConfig:
                  "${mountConfig.hostPath}:${mountPoint}${lib.optionalString mountConfig.isReadOnly ":ro"}"
                ) containerConfig.userMounts)
                ++ map (path: "${path}:${path}:ro") (sopsFilePaths containerConfig);
            };
          in
          lib.mapAttrs mkOciConfig ociContainers;
      };
    };
}
