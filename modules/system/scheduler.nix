{
  flake.modules.nixos.scheduler =
    { config, lib, ... }:
    let
      cfg = config.modules.nixos.scheduler;
    in
    {
      options.modules.nixos.scheduler = {
        enable = lib.mkOption {
          type = lib.types.bool;
          default = !config.boot.isContainer;
          description = "Run a sched_ext scheduler; the kernel falls back to EEVDF if it exits";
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
      };

      config = lib.mkIf cfg.enable {
        services.scx-loader = {
          enable = true;
          config = {
            default_sched = cfg.name;
            default_mode = cfg.mode;
          };
        };
      };
    };
}
