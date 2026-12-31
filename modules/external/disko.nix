{ inputs, ... }:
{
  flake.modules.nixos.disko =
    {
      config,
      lib,
      ...
    }:
    let
      cfg = config.modules.nixos.disko;

      mkDisk =
        name: diskConfig:
        let
          inherit (diskConfig)
            device
            format
            mountpoint
            isBootable
            destroy
            windowsSize
            ;
          partitionName = if mountpoint == "/" then "root" else name;
          partitionTemplates = {
            efi = {
              priority = 500; # First on the disk, before the Windows partitions
              type = "EF00";
              size = "1G";
              content = {
                type = "filesystem";
                format = "vfat";
                mountpoint = "/boot";
                mountOptions = [ "umask=0077" ];
              };
            };
            # No `content`: left unformatted for Windows Setup, whose bootloader systemd-boot finds in the ESP
            msr = {
              priority = 600;
              type = "0C01"; # Microsoft reserved
              size = "16M";
            };
            windows = {
              priority = 700;
              type = "0700"; # Microsoft basic data
              size = windowsSize;
            };
            ext4 = {
              size = "100%";
              content = {
                type = "filesystem";
                format = "ext4";
                inherit mountpoint;
                mountOptions = [
                  "defaults"
                  "noatime" # No inode write on every read
                ];
              };
            };
          };
        in
        {
          inherit device destroy;
          type = "disk";
          content = {
            type = "gpt";
            partitions = {
              ESP = lib.mkIf isBootable partitionTemplates.efi;
              MSR = lib.mkIf (windowsSize != null) partitionTemplates.msr;
              windows = lib.mkIf (windowsSize != null) partitionTemplates.windows;
              "${partitionName}" = partitionTemplates.${format};
            };
          };
        };

      diskOpts = {
        options = {
          device = lib.mkOption {
            type = lib.types.str;
            description = "Disk device identifier";
          };

          format = lib.mkOption {
            type = lib.types.enum [ "ext4" ];
            default = "ext4";
            description = "Format of the main partition";
          };

          mountpoint = lib.mkOption {
            type = lib.types.nullOr lib.types.str;
            default = "/";
            description = "Mountpoint of the main partition";
          };

          isBootable = lib.mkOption {
            type = lib.types.bool;
            default = false;
            description = "Whether the disk has the /boot partition";
          };

          windowsSize = lib.mkOption {
            type = lib.types.nullOr (lib.types.strMatching "[0-9]+[MGT]");
            default = null;
            example = "100G";
            description = "Size of a partition left for Windows, installed after NixOS (null for none)";
          };

          destroy = lib.mkOption {
            type = lib.types.bool;
            default = true;
            description = ''
              If false, disko will not wipe or destroy this disk's contents
              during the destroy stage
            '';
          };
        };
      };

    in
    {
      imports = [ inputs.disko.nixosModules.disko ];

      options.modules.nixos.disko = {
        disks = lib.mkOption {
          type = lib.types.attrsOf (lib.types.submodule diskOpts);
          default = { };
          description = "Attribute set defining system disks";
        };
      };

      config = {
        disko.devices.disk = lib.mapAttrs mkDisk cfg.disks;

        # As Windows does: else each system shifts the other's clock
        time.hardwareClockInLocalTime = lib.mkIf (lib.any (disk: disk.windowsSize != null) (
          lib.attrValues cfg.disks
        )) (lib.mkDefault true);
      };
    };
}
