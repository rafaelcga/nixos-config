# All container options: `modules.nixos.containers.*` (services, vpns, bridge, backup...)
{
  flake.modules.nixos.containers =
    { config, lib, ... }:
    let
      cfg = config.modules.nixos.containers;
      localLib = config.lib.local;
      # The submodules below shadow `config`
      userGroup = config.users.users.${config.modules.nixos.user.name}.group;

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
              default = userGroup;
              readOnly = true;
              internal = true;
              description = "Container's main user account group";
            };
          };
        };

      vpnOpts =
        { config, name, ... }:
        {
          options = {
            uid = lib.mkOption {
              type = lib.types.int;
              description = "Unique ID of the VPN container (see `services.<name>.uid`)";
            };

            containerName = lib.mkOption {
              type = lib.types.str;
              default = "vpn-${name}";
              readOnly = true;
              internal = true;
              description = "Name of the VPN container (`services.<containerName>`)";
            };

            secretsPrefix = lib.mkOption {
              type = lib.types.str;
              default = "wireguard/proton/${name}";
              readOnly = true;
              internal = true;
              description = "sops path of the WireGuard config's `public_key`, `private_key` and `endpoint`";
            };

            portForwarding = lib.mkEnableOption ''
              NAT-PMP port forwarding (Proton P2P servers) to the one container using the VPN.
              It gets the port in `forwardedPort.file` and must listen on it
            '';

            portDir = lib.mkOption {
              type = lib.types.str;
              default = "/run/vpn-ports/${name}";
              readOnly = true;
              internal = true;
              description = "Host directory sharing the forwarded port with the container using the VPN";
            };

            users = lib.mkOption {
              type = lib.types.attrsOf lib.types.raw;
              # `vpn` first: VPN containers' `enable` depends on this
              default = lib.filterAttrs (
                _: containerConfig: containerConfig.vpn == name && containerConfig.enable
              ) cfg.services;
              readOnly = true;
              internal = true;
              description = "Enabled containers routed through the VPN";
            };

            enable = lib.mkOption {
              type = lib.types.bool;
              default = config.users != { };
              readOnly = true;
              internal = true;
              description = "Whether the VPN container runs: only while a container uses it";
            };
          };
        };

      mountOpts =
        { name, ... }:
        {
          options = {
            hostPath = lib.mkOption {
              type = lib.types.str;
              default = name;
              defaultText = lib.literalExpression "<mount point>";
              description = "Location of the host path to be mounted. Defaults to the mount point.";
            };

            isReadOnly = lib.mkOption {
              type = lib.types.bool;
              default = true;
              description = "Determine whether the mounted path will be accessed in read-only mode.";
            };
          };
        };

      ownerOption = lib.mkOption {
        type = lib.types.enum [
          "root"
          "container"
        ];
        default = "root";
        description = ''
          Owner of the file on the host: root (sops-nix default; e.g. for systemd credentials)
          or the shared container user
        '';
      };

      secretOpts = {
        options = {
          owner = ownerOption;
          mount = lib.mkEnableOption "mounting it read-only at the same path, for the container to read";
        };
      };

      templateOpts = {
        options = {
          owner = ownerOption;
          content = lib.mkOption {
            type = lib.types.lines;
            description = "Template content, with `config.sops.placeholder` values";
          };
        };
      };

      serviceOpts =
        { config, name, ... }:
        {
          options = {
            enable = lib.mkEnableOption "Enable container@${name}";

            name = lib.mkOption {
              type = lib.types.str;
              default = name;
              readOnly = true;
              internal = true;
              description = "Container name";
            };

            uid = lib.mkOption {
              type = lib.types.int;
              description = "Unique ID for the container";
            };

            engine = lib.mkOption {
              type = lib.types.enum [
                "nspawn"
                "oci"
              ];
              default = "nspawn";
              description = "The container engine to use for this service.";
            };

            serviceName = lib.mkOption {
              type = lib.types.str;
              default = if config.engine == "oci" then "podman-${name}" else "container@${name}";
              readOnly = true;
              internal = true;
              description = "Name of the container's systemd service (`systemd.services.<name>`)";
            };

            unitName = lib.mkOption {
              type = lib.types.str;
              default = "${config.serviceName}.service";
              readOnly = true;
              internal = true;
              description = "The container's systemd unit, e.g. for `restartUnits` or dependencies";
            };

            image = lib.mkOption {
              type = lib.types.nullOr lib.types.str;
              default = null;
              description = "The container image to use (Required if engine is 'oci').";
            };

            address = lib.mkOption {
              type = lib.types.str;
              default = localLib.addToAddress cfg.bridge.ipv4.host config.uid;
              readOnly = true;
              internal = true;
              description = "IPv4 of the container on the bridge";
            };

            address6 = lib.mkOption {
              type = lib.types.str;
              default = localLib.addToAddress cfg.bridge.ipv6.host config.uid;
              readOnly = true;
              internal = true;
              description = "IPv6 of the container on the bridge";
            };

            ociNetwork = lib.mkOption {
              type = lib.types.str;
              default = if config.vpn != null then "containers-vpn-${config.vpn}" else "containers";
              readOnly = true;
              internal = true;
              description = "Podman network on the bridge (see `modules.nixos.containers.ociNetworks`)";
            };

            ociHostId = lib.mkOption {
              type = lib.types.ints.between 0 65535;
              default = 0;
              description = ''
                OCI: UID/GID inside the container that is the host's container user/group, so
                its files are owned by them. 0 (root inside) suits images that run as root or
                take PUID/PGID; set the image's user for the others (it then runs as it). Other
                IDs map to an unprivileged range of their own
              '';
            };

            hostPort = lib.mkOption {
              type = lib.types.nullOr lib.types.port;
              default = null;
              description = "Host port to map to exposed container port";
            };

            hostPorts = lib.mkOption {
              type = lib.types.attrsOf (lib.types.nullOr lib.types.port);
              default = { };
              description = "Host ports to map to exposed services in the container";
            };

            containerPort = lib.mkOption {
              type = lib.types.nullOr lib.types.port;
              default = null;
              internal = true;
              description = "Exposed container port";
            };

            containerPorts = lib.mkOption {
              type = lib.types.attrsOf (lib.types.nullOr lib.types.port);
              default = { };
              internal = true;
              description = "Exposed container services mapped to their ports";
            };

            portMappings = lib.mkOption {
              type = lib.types.listOf lib.types.attrs;
              default =
                let
                  services = lib.attrNames (lib.intersectAttrs config.containerPorts config.hostPorts);
                  mkMapping = service: {
                    inherit service;
                    hostPort = config.hostPorts.${service};
                    containerPort = config.containerPorts.${service};
                  };
                  isComplete = mapping: mapping.hostPort != null && mapping.containerPort != null;
                in
                lib.filter isComplete (map mkMapping services);
              readOnly = true;
              internal = true;
              description = "Services exposed on the host: `{ service, hostPort, containerPort }`";
            };

            urls = lib.mkOption {
              type = lib.types.attrsOf lib.types.str;
              default = lib.mapAttrs (_: port: "http://${config.address}:${toString port}") (
                lib.filterAttrs (_: port: port != null) config.containerPorts
              );
              readOnly = true;
              internal = true;
              description = "Bridge URL of each of `containerPorts`";
            };

            url = lib.mkOption {
              type = lib.types.nullOr lib.types.str;
              default = config.urls.${name} or null;
              readOnly = true;
              internal = true;
              description = "Bridge URL of the main service (`containerPort`)";
            };

            secrets = lib.mkOption {
              type = lib.types.attrsOf (lib.types.submodule secretOpts);
              default = { };
              example = {
                "app/api_key" = {
                  owner = "container";
                  mount = true;
                };
              };
              description = ''
                sops secrets the container uses, by name: declared, and restarting it on change.
                With `mount`, readable inside at their host path (`config.sops.secrets.<name>.path`)
              '';
            };

            templates = lib.mkOption {
              type = lib.types.attrsOf (lib.types.submodule templateOpts);
              default = { };
              description = ''
                sops templates the container uses, by name: declared, restarting it on change, and
                mounted read-only at their host path (`config.sops.templates.<name>.path`)
              '';
            };

            userMounts = lib.mkOption {
              type = lib.types.attrsOf (lib.types.submodule mountOpts);
              default = { };
              description = ''
                Attribute set of user owned directories to be mounted to the containers.
                WARNING: Their owner and group will be mapped to be that of the user;
                do not mount system directories
              '';
            };

            dataDir = lib.mkOption {
              type = lib.types.nullOr lib.types.str;
              default = null;
              internal = true;
              description = "Path of aggregated data from the container to mount at ${cfg.dataDir}";
            };

            gpuPassthrough = lib.mkOption {
              type = lib.types.bool;
              default = false;
              description = ''
                Whether to passthrough the host GPU devices to the container.
              '';
            };

            memoryLimit = lib.mkOption {
              type = lib.types.nullOr lib.types.ints.positive;
              default = null;
              example = 4;
              description = ''
                Most memory the container can use, in GiB, page cache included (and as much
                swap): a leak then can't starve the others
              '';
            };

            background = lib.mkOption {
              type = lib.types.bool;
              default = false;
              description = ''
                Whether the container yields the CPU to everything else (`scheduler.background`),
                e.g. for transcodes
              '';
            };

            vpn = lib.mkOption {
              type = lib.types.nullOr (lib.types.enum (lib.attrNames cfg.vpns));
              default = null;
              description = "VPN (`modules.nixos.containers.vpns`) routing the container's traffic";
            };

            forwardedPort = {
              file = lib.mkOption {
                type = lib.types.str;
                default = "/run/forwarded-port/port";
                readOnly = true;
                internal = true;
                description = ''
                  With a port-forwarding `vpn`: file holding the forwarded port, inside the
                  container. Absent until the VPN gets one
                '';
              };

              restartUnits = lib.mkOption {
                type = lib.types.listOf lib.types.str;
                default = [ ];
                example = [ "qbittorrent.service" ];
                description = ''
                  nspawn: units in the container to restart when the forwarded port changes.
                  OCI containers restart whole
                '';
              };

              command = lib.mkOption {
                type = lib.types.lines;
                default = "";
                example = ''curl -d "port=$PORT" http://127.0.0.1:8080/api/port'';
                description = ''
                  nspawn: shell commands run in the container when the forwarded port changes,
                  with it in `$PORT`, e.g. to apply it live instead of through `restartUnits`
                '';
              };

              environmentVariable = lib.mkOption {
                type = lib.types.nullOr lib.types.str;
                default = null;
                example = "TORRENTING_PORT";
                description = "OCI: environment variable set to the forwarded port, for images taking it so";
              };
            };

            enableBackup = lib.mkOption {
              type = lib.types.bool;
              default = true;
              description = "Whether to backup this container's dataDir";
            };

            stopDuringBackup = lib.mkOption {
              type = lib.types.bool;
              default = true;
              description = ''
                Whether to stop the container while its dataDir is backed up, so databases
                are captured in a consistent state.
              '';
            };

            excludeFromBackup = lib.mkOption {
              type = lib.types.listOf lib.types.str;
              default = [ ];
              example = [ "downloads/**" ];
              description = "List of paths or patterns relative to the container's dataDir to exclude";
            };

            cleanDirs = lib.mkOption {
              type = lib.types.listOf lib.types.str;
              default = [ ];
              example = [ "downloads" ];
              description = ''
                Directories relative to the container's dataDir whose contents are deleted
                once unused for `cleanAge` (systemd-tmpfiles `e` rules, run daily)
              '';
            };

            sharedUserServices = lib.mkOption {
              type = lib.types.listOf lib.types.str;
              default = [ ];
              example = [ "ntfy-sh" ];
              description = ''
                `DynamicUser` services inside the (nspawn) container to run as the shared
                container user instead: a dynamic user can't own the bind-mounted dataDir
              '';
            };

            caddy = lib.mkOption {
              type = lib.types.attrsOf (
                lib.types.submodule {
                  # Any other `modules.nixos.caddy.virtualHosts` option (loginPaths, extraConfig...)
                  freeformType = lib.types.attrsOf lib.types.anything;
                  options.service = lib.mkOption {
                    type = lib.types.str;
                    default = name;
                    description = "Service of `containerPorts` to proxy to";
                  };
                }
              );
              default = { };
              description = ''
                Caddy virtual hosts (by subdomain) proxying to this container, at its address
                and the service's container port
              '';
            };

            environment = lib.mkOption {
              type = lib.types.attrsOf lib.types.str;
              default = { };
              example = {
                DATABASE_HOST = "db.example.com";
                DATABASE_PORT = "3306";
              };
              description = "Environment variables to set for this OCI container";
            };

            environmentFiles = lib.mkOption {
              type = lib.types.listOf lib.types.path;
              default = [ ];
              description = "Environment files for this OCI container, e.g. sops templates with secrets";
            };

            extraOptions = lib.mkOption {
              type = lib.types.listOf lib.types.str;
              default = [ ];
              example = [ "--shm-size=1g" ];
              description = "Extra `podman run` options for this OCI container";
            };
          };

          config = lib.mkIf (config.containerPort != null) {
            hostPorts.${name} = lib.mkDefault config.hostPort;
            containerPorts.${name} = lib.mkDefault config.containerPort;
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

        services = lib.mkOption {
          type = lib.types.attrsOf (lib.types.submodule serviceOpts);
          default = { };
          description = "Enabled containers";
        };

        vpns = lib.mkOption {
          type = lib.types.attrsOf (lib.types.submodule vpnOpts);
          default = { };
          description = ''
            Proton VPN WireGuard tunnels, each in a container (`vpn-<name>`) gatewaying those with
            `services.<name>.vpn` set to it. Started only while one of them is enabled
          '';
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

        lanSubnets4 = lib.mkOption {
          type = lib.types.listOf lib.types.str;
          default = lib.filter (subnet: !lib.hasInfix ":" subnet) cfg.lanSubnets;
          readOnly = true;
          internal = true;
          description = "The IPv4 ones of `lanSubnets`: those bypassing the (IPv4-only) VPN tunnels";
        };

        vpnContainerNames = lib.mkOption {
          type = lib.types.listOf lib.types.str;
          default = lib.mapAttrsToList (_: vpn: vpn.containerName) cfg.vpns;
          readOnly = true;
          internal = true;
          description = "Names of the VPN containers, running or not";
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

        backup = {
          enable = lib.mkOption {
            type = lib.types.bool;
            default = true;
            description = "Enable restic automatic backup of containers' data";
          };

          remotePath = lib.mkOption {
            type = lib.types.str;
            default = "proton:backups/containers-restic";
            description = "rclone remote and path holding the restic repository";
          };

          extraExcludes = lib.mkOption {
            type = lib.types.listOf lib.types.str;
            default = [ ];
            description = "Additional restic patterns, relative to dataDir, to exclude from the backup";
          };

          forgetArgs = lib.mkOption {
            type = lib.types.listOf lib.types.str;
            default = [
              "--keep-daily=7"
              "--keep-weekly=4"
              "--keep-monthly=6"
            ];
            description = "Retention policy passed to `restic forget`";
          };
        };
      };
    };
}
