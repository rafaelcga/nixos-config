{
  inputs,
  config,
  lib,
  pkgs,
  userName,
  localLib,
  ...
}:
let
  cfg = config.modules.nixos.containers;
  user = config.users.users.${userName};

  enabledContainers = lib.filterAttrs (_: containerConfig: containerConfig.enable) cfg.services;
  withEngine =
    engine: lib.filterAttrs (_: containerConfig: containerConfig.engine == engine) enabledContainers;
  nspawnContainers = withEngine "nspawn";
  ociContainers = withEngine "oci";

  userMountPaths = lib.unique (
    lib.concatMap (
      containerConfig: lib.mapAttrsToList (_: mount: mount.hostPath) containerConfig.userMounts
    ) (lib.attrValues enabledContainers)
  );
  # Shared with other containers, e.g. qBittorrent's downloads: create them up front, as
  # setfacl and podman (bind mount sources) fail on missing paths
  dataDirMountPaths = lib.filter (lib.hasPrefix "${cfg.dataDir}/") userMountPaths;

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
  imports = [
    ./services
    ./backup.nix
  ];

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

    services = lib.mkOption {
      type = lib.types.attrsOf (
        lib.types.submoduleWith {
          modules = [ ./container-options.nix ];
          specialArgs = {
            inherit inputs localLib;
            hostConfig = config;
          };
        }
      );
      default = { };
      description = "Enabled containers";
    };

    lanSubnets = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [
        config.modules.nixos.home-vpn.network.subnet
        "172.16.0.0/12"
        "192.168.0.0/16"
        "${cfg.bridge.ipv6.address}/${toString cfg.bridge.ipv6.mask}"
      ];
      description = "Subnets considered local: allowed to query DNS and, IPv4 ones, bypassing the VPN";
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
      in
      [
        # Container IPs are derived from `uid`, so a duplicate would silently collide
        {
          assertion = findDuplicates uids == [ ];
          message = "modules.nixos.containers: duplicate container uids: ${toString (findDuplicates uids)}";
        }
        # Would fail at runtime: podman can't bind, nspawn DNAT rules shadow each other
        {
          assertion = findDuplicates hostPorts == [ ];
          message = "modules.nixos.containers: duplicate host ports: ${toString (findDuplicates hostPorts)}";
        }
        {
          assertion = withoutImage == [ ];
          message = "modules.nixos.containers: OCI containers without an `image`: ${toString withoutImage}";
        }
      ];

    modules.nixos.notify.onFailure =
      lib.mapAttrsToList (_: containerConfig: containerConfig.serviceName) enabledContainers
      ++ lib.optional (ociContainers != { }) "podman-update-images"
      ++ lib.optional (userMountPaths != [ ]) "setfacl-user-mounts";

    # Plain OCI containers are reached through their published host port on the bridge
    # host; the others at their own address
    modules.nixos.caddy.virtualHosts = lib.mkIf config.modules.nixos.caddy.enable (
      lib.concatMapAttrs (
        _: containerConfig:
        lib.mapAttrs (
          _: vhost:
          removeAttrs vhost [ "service" ]
          // {
            originHost = containerConfig.address;
            originPort =
              if containerConfig.engine == "oci" && !containerConfig.behindVpn then
                containerConfig.hostPorts.${vhost.service}
              else
                containerConfig.containerPorts.${vhost.service};
          }
        ) containerConfig.caddy
      ) enabledContainers
    );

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

      # Open ports of OCI containers to the bridge
      firewall.interfaces =
        let
          uniqueOciPorts = lib.unique (
            lib.concatMap (containerConfig: map (mapping: mapping.hostPort) containerConfig.portMappings) (
              lib.attrValues ociContainers
            )
          );
        in
        {
          "${config.modules.nixos.networking.defaultInterface}".allowedTCPPorts = uniqueOciPorts;
          "${cfg.bridge.name}".allowedTCPPorts = uniqueOciPorts;
        };
    };

    users.users."${cfg.user.name}" = {
      inherit (cfg.user) uid group;
      isSystemUser = true;
      createHome = true;
      home = "${cfg.dataDir}/.container-home";
      linger = true;
      autoSubUidGidRange = true;
      extraGroups = [ "podman" ];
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
          # per-container labels and per-user rootless timers)
          (lib.mkIf (ociContainers != { }) {
            "podman-update-images" = {
              description = "Pull newer OCI images and restart their containers";
              wants = [ "network-online.target" ];
              after = [ "network-online.target" ];
              # newuidmap/newgidmap for rootless pulls
              path = [ "/run/wrappers" ];
              serviceConfig = {
                Type = "oneshot";
                ExecStart = lib.getExe (
                  pkgs.writeShellApplication {
                    name = "podman-update-images";
                    runtimeInputs = [
                      config.virtualisation.podman.package
                      config.systemd.package
                      pkgs.util-linux
                    ];
                    text = ''
                      failed=0

                      # As the container's own podman user, like its unit (rootless storage)
                      update() {
                        local name="$1" image="$2" user="$3" group="$4" home="$5" unit="$6"
                        pm() {
                          if [[ $user == root ]]; then
                            podman "$@"
                          else
                            # No PAM session (unlike runuser), so no login lines in the journal
                            setpriv --reuid "$user" --regid "$group" --init-groups -- \
                              env HOME="$home" podman "$@"
                          fi
                        }

                        local running latest
                        running="$(pm container inspect --format '{{.Image}}' "$name" 2>/dev/null || true)"
                        if ! pm pull --quiet "$image" >/dev/null; then
                          echo "$name: failed to pull $image" >&2
                          failed=1
                          return
                        fi
                        latest="$(pm image inspect --format '{{.Id}}' "$image")"

                        if [[ $running == "$latest" ]]; then
                          echo "$name: up to date"
                        else
                          echo "$name: new image, restarting"
                          systemctl try-restart "$unit" || failed=1
                        fi
                      }

                    ''
                    + lib.concatMapStringsSep "\n" (
                      name:
                      let
                        inherit (config.virtualisation.oci-containers.containers.${name}.podman) user;
                      in
                      "update ${
                        lib.escapeShellArgs [
                          name
                          ociContainers.${name}.image
                          user
                          config.users.users.${user}.group
                          config.users.users.${user}.home
                          ociContainers.${name}.unitName
                        ]
                      }"
                    ) (lib.attrNames ociContainers)
                    + ''

                      exit "$failed"
                    '';
                  }
                );
              };
            };
          })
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

          allowedDevices =
            let
              mkAllowedDevice = node: {
                inherit node;
                modifier = "rw";
              };
            in
            lib.mkIf containerConfig.gpuPassthrough (lib.map mkAllowedDevice cfg.gpuDevices);

          bindMounts = lib.mkMerge [
            (lib.mkIf (containerConfig.dataDir != null) {
              "${containerConfig.dataDir}" = {
                hostPath = "${cfg.dataDir}/${name}";
                isReadOnly = false;
              };
            })
            (
              let
                mkValuePairs = name: {
                  inherit name;
                  value = {
                    isReadOnly = false;
                  };
                };
                gpuBindMounts = lib.listToAttrs (lib.map mkValuePairs cfg.gpuDevices);
              in
              lib.mkIf containerConfig.gpuPassthrough gpuBindMounts
            )
            containerConfig.userMounts
          ];

          config = lib.mkMerge [
            {
              imports = [ "${inputs.self}/modules/nixos/system/nix-impl.nix" ];

              modules.nixos.nix-impl = config.modules.nixos.nix-impl;

              # systemd-resolved, working around
              # https://github.com/NixOS/nixpkgs/issues/162686
              networking.useHostResolvConf = lib.mkForce false;
              services.resolved.enable = true;

              users.users."${cfg.user.name}" = {
                inherit (cfg.user) uid group;
                isSystemUser = true;
              };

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
              imports = [ "${inputs.self}/modules/nixos/hardware/graphics.nix" ];

              _module.args.userName = cfg.user.name;
              modules.nixos.graphics = config.modules.nixos.graphics;
              # Unfree GPU packages (Intel); the host allows them in hosts/default.nix
              nixpkgs.config.allowUnfree = true;
            })
          ];
        };
      in
      lib.mapAttrs mkNspawnConfig nspawnContainers;

    virtualisation.oci-containers.containers =
      let
        mkOciConfig = name: containerConfig: {
          inherit (containerConfig) image environment;

          podman.user = cfg.user.name;
          # Updated by `podman-update-images`: no registry check on every (re)start
          pull = "missing";

          ports = map (
            mapping: "0.0.0.0:${toString mapping.hostPort}:${toString mapping.containerPort}"
          ) containerConfig.portMappings;

          volumes =
            (lib.optionals (containerConfig.dataDir != null) [
              "${cfg.dataDir}/${name}:${containerConfig.dataDir}"
            ])
            ++ (lib.mapAttrsToList (
              mountPoint: mountConfig:
              "${mountConfig.hostPath}:${mountPoint}${lib.optionalString mountConfig.isReadOnly ":ro"}"
            ) containerConfig.userMounts);
        };
      in
      lib.mapAttrs mkOciConfig ociContainers;
  };
}
