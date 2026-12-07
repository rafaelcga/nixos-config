{
  hostConfig,
  localLib,
  config,
  lib,
  name,
  ...
}:
let
  cfg = hostConfig.modules.nixos.containers;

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
in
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
      default =
        if config.engine == "oci" && !config.behindVpn then
          cfg.bridge.ipv4.host
        else
          localLib.addToAddress cfg.bridge.ipv4.host config.uid;
      readOnly = true;
      internal = true;
      description = "IPv4 of the container (bridge host for plain OCI, unique bridge IP otherwise)";
    };

    address6 = lib.mkOption {
      type = lib.types.str;
      default =
        if config.engine == "oci" then
          cfg.bridge.ipv6.host
        else
          localLib.addToAddress cfg.bridge.ipv6.host config.uid;
      readOnly = true;
      internal = true;
      description = "IPv6 of the container (bridge host for plain OCI, unique bridge IP otherwise)";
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

    behindVpn = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = "Whether to protect the container behind a VPN";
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
        Caddy virtual hosts (by subdomain) proxying to this container. The origin is
        derived from the engine: published host port for plain OCI, else the container's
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
  };

  config = lib.mkMerge [
    (lib.mkIf (config.containerPort != null) {
      hostPorts."${name}" = lib.mkDefault config.hostPort;
      containerPorts."${name}" = lib.mkDefault config.containerPort;
    })
  ];
}
