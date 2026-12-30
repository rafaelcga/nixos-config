# CPU scheduling policy: which scheduler runs, and what yields the CPU to the rest
{
  flake.modules.nixos.scheduler =
    { config, lib, ... }:
    let
      cfg = config.modules.nixos.scheduler;
      inherit (cfg) background;
    in
    {
      options.modules.nixos.scheduler = {
        enable = lib.mkOption {
          type = lib.types.bool;
          default = !config.boot.isContainer;
          description = "Run a sched_ext scheduler, instead of the kernel's EEVDF (also the fallback if it exits)";
        };

        name = lib.mkOption {
          type = lib.types.str;
          default = "scx_lavd";
          description = "sched_ext scheduler started at boot";
        };

        mode = lib.mkOption {
          type = lib.types.enum [
            "Auto"
            "Gaming"
            "LowLatency"
            "PowerSave"
            "Server"
          ];
          default = "Auto";
          description = "scx_loader mode, mapped to the scheduler's flags";
        };

        background = {
          services = lib.mkOption {
            type = lib.types.listOf lib.types.str;
            default = [ ];
            example = [ "nix-daemon" ];
            description = "Services (without `.service`) that yield the CPU to everything else, under any scheduler";
          };

          weight = lib.mkOption {
            type = lib.types.ints.between 1 10000;
            default = 20;
            description = "CPU weight of all background services together (other slices: 100)";
          };

          nice = lib.mkOption {
            type = lib.types.ints.between 0 19;
            default = 10;
            description = "Nice value of each background service, for schedulers that ignore weights";
          };

          slice = lib.mkOption {
            type = lib.types.str;
            default = "background.slice";
            readOnly = true;
            description = "Slice of the background services, for processes started outside their unit";
          };
        };
      };

      config = lib.mkMerge [
        (lib.mkIf cfg.enable {
          services.scx-loader = {
            enable = true;
            config = {
              default_sched = cfg.name;
              default_mode = cfg.mode;
            };
          };
        })
        (lib.mkIf (background.services != [ ]) {
          systemd = {
            # A top-level slice: weights only compete between siblings, and `Nice` within a cgroup.
            # EEVDF goes by the slice; scx_lavd ignores weights and goes, loosely, by `Nice`
            slices.${lib.removeSuffix ".slice" background.slice} = {
              description = "Services that yield the CPU";
              sliceConfig.CPUWeight = background.weight;
            };

            services = lib.genAttrs background.services (_: {
              serviceConfig = {
                Slice = lib.mkForce background.slice; # nspawn containers set their own
                Nice = background.nice;
              };
            });
          };
        })
      ];
    };
}
