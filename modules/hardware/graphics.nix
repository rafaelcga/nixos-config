{
  flake.modules.nixos.graphics =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      userName = config.modules.nixos.user.name;
      cfg = config.modules.nixos.graphics;

      vendorPackages = with pkgs; {
        intel = [
          vpl-gpu-rt
          intel-media-driver
          intel-compute-runtime
        ]
        ++ lib.optionals cfg.enable32Bit [
          driversi686Linux.intel-media-driver
        ];
        amd = [ ];
        nvidia = [ ];
      };
      extraPackages = lib.concatMap (vendor: vendorPackages.${vendor}) cfg.vendors;
    in
    {
      options.modules.nixos.graphics = {
        enable = lib.mkEnableOption "Enable graphics";

        enable32Bit = lib.mkOption {
          default = false;
          type = lib.types.bool;
          description = "Whether to enable 32-bit drivers";
        };

        vendors = lib.mkOption {
          default = [ ];
          type = lib.types.listOf (
            lib.types.enum [
              "intel"
              "amd"
              "nvidia"
            ]
          );
          description = ''
            List of one or more GPU vendors in the system. Supported values:
            - "intel"
            - "amd"
            - "nvidia"
          '';
        };
      };

      config = lib.mkIf cfg.enable (
        lib.mkMerge [
          {
            hardware = {
              # Not `enableAllFirmware`: its extras can fail to build. Microcode updates follow this
              enableRedistributableFirmware = !config.boot.isContainer;
              graphics = lib.mkDefault {
                inherit (cfg) enable enable32Bit;
                inherit extraPackages;
              };
            };

            users.users.${userName}.extraGroups = [
              "video"
              "render"
            ];
          }
          (lib.mkIf (lib.elem "intel" cfg.vendors) {
            boot.kernelParams = lib.mkIf (!config.boot.isContainer) [ "i915.enable_guc=3" ];
            services.xserver.videoDrivers = lib.mkIf (!config.boot.isContainer) [ "modesetting" ];
            environment.sessionVariables.LIBVA_DRIVER_NAME = "iHD";
          })
          (lib.mkIf (lib.elem "amd" cfg.vendors && !config.boot.isContainer) {
            services.xserver.videoDrivers = [ "amdgpu" ];
            # Before the login screen. Not next to NVIDIA, whose initrd is large and already has a driver
            hardware.amdgpu.initrd.enable = lib.mkDefault (!lib.elem "nvidia" cfg.vendors);
          })
          (lib.mkIf (lib.elem "nvidia" cfg.vendors && !config.boot.isContainer) {
            hardware.nvidia.open = true;
            services.xserver.videoDrivers = [ "nvidia" ];
            # Loaded in the initrd: in stage 2 the connectors get other names, which loses COSMIC's display layout
            boot.initrd.kernelModules = [
              "nvidia"
              "nvidia_modeset"
              "nvidia_uvm"
              "nvidia_drm"
            ];
          })
        ]
      );
    };
}
