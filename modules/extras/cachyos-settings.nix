{
  flake.modules.nixos.cachyos-settings =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      inherit (pkgs.local) cachyos-settings;
      cfg = config.modules.nixos.cachyos-settings;
    in
    {
      options.modules.nixos.cachyos-settings = {
        enable = lib.mkOption {
          type = lib.types.bool;
          default = !config.boot.isContainer;
          description = "Enable CachyOS optimizations";
        };
      };

      config = lib.mkIf cfg.enable {
        # No ananicy-cpp: its renicing skews sched_ext's own latency heuristics
        services.udev = {
          enable = true;
          packages = [ cachyos-settings ];
        };

        # Fewer THP allocation stalls (compaction deferred to kcompactd)
        systemd.tmpfiles.rules = [ "w! /sys/kernel/mm/transparent_hugepage/defrag - - - - defer+madvise" ];

        # Split locks are throttled by default, stuttering some (often Windows) games
        boot.kernel.sysctl."kernel.split_lock_mitigate" = 0;

        environment = {
          etc = {
            "sysctl.d/70-cachyos-settings.conf".source =
              "${cachyos-settings}/lib/sysctl.d/70-cachyos-settings.conf";
            "security/limits.d/20-audio.conf".source =
              "${cachyos-settings}/etc/security/limits.d/20-audio.conf";
          };

          sessionVariables = {
            __GL_SHADER_DISK_CACHE_SIZE = "12000000000"; # NVIDIA GPU cache
            MESA_SHADER_CACHE_MAX_SIZE = "12G"; # AMD GPU cache
          };
        };
      };
    };
}
