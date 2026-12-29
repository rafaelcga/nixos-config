# All that CachyOS' `cachyos-settings` package sets up, except what contacts its servers. Its files
# are used as they are, unless NixOS writes the same setting: its option then defaults to upstream's.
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

      modprobeFiles = lib.listToAttrs (
        map
          (name: {
            name = "modprobe.d/cachyos-${name}.conf";
            value.source = "${cachyos-settings}/lib/modprobe.d/${name}.conf";
          })
          [
            "amdgpu"
            "blacklist"
            "nvidia"
          ]
      );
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
        services = {
          # Its renicing skews sched_ext's own latency heuristics
          ananicy.enable = lib.mkDefault (!config.modules.nixos.scheduler.enable);

          resolved.enable = lib.mkDefault true;

          udev = {
            enable = true;
            packages = [ cachyos-settings ];
          };

          journald.settings.Journal.SystemMaxUse = lib.mkDefault "50M";

          timesyncd = {
            servers = lib.mkDefault [ "time.cloudflare.com" ];
            # NixOS' NTP pool in place of Arch's
            fallbackServers = lib.mkDefault ([ "time.google.com" ] ++ config.networking.timeServers);
          };
        };

        systemd = {
          # Units, drop-ins (oomd, delegation, rtkit) and generators (user slices' oomd, xswap over zram)
          packages = [ cachyos-settings ];
          tmpfiles.packages = [ cachyos-settings ];

          oomd.enable = lib.mkDefault true;

          # NixOS ignores the [Install] section of packaged units
          paths.cachyos-iw-set-regdomain.wantedBy = [ "multi-user.target" ];

          # NixOS only restarts it for its own file
          services.systemd-sysctl.restartTriggers = [
            config.environment.etc."sysctl.d/70-cachyos-settings.conf".source
          ];

          # At 5 mount events a second, the default, boot holds back /boot and /home
          managerEnvironment.SYSTEMD_DEFAULT_MOUNT_RATE_LIMIT_BURST = lib.mkDefault "50";

          settings.Manager = {
            DefaultTimeoutStopSec = lib.mkDefault "10s";
            DefaultLimitNOFILE = lib.mkDefault "2048:2097152";
          };
          user.settings.Manager = {
            DefaultTimeoutStopSec = lib.mkDefault "10s";
            DefaultLimitNOFILE = lib.mkDefault "1024:1048576";
          };
        };

        boot = {
          # Proton uses it when present, but nothing autoloads it
          kernelModules = [ "ntsync" ];

          # The initrd only gets NixOS' own modprobe file, but may load the GPU drivers
          initrd.systemd.contents = lib.mapAttrs' (name: lib.nameValuePair "/etc/${name}") modprobeFiles;

          # From `cachyos-gaming-meta`: split locks are throttled by default, stuttering some games
          kernel.sysctl."kernel.split_lock_mitigate" = 0;
        };

        # zram-generator.conf
        zramSwap = {
          enable = lib.mkDefault true;
          memoryPercent = lib.mkDefault 100;
          priority = lib.mkDefault 100;
          algorithm = lib.mkDefault "zstd";
        };

        networking.networkmanager.dns = lib.mkDefault "systemd-resolved";

        # For the regulatory domain service
        hardware.wirelessRegulatoryDatabase = lib.mkDefault true;

        # The GNOME login screen's logo
        programs.dconf.profiles = lib.mkIf config.services.displayManager.gdm.enable {
          gdm.databases = lib.mkBefore [
            { settings."org/gnome/login-screen".logo = "${cachyos-settings}/share/icons/cachyos.svg"; }
          ];
        };

        # PAM doesn't read limits.d. Last, as the last match wins: over the audio module's rtprio
        security.pam.loginLimits = lib.mkAfter [
          {
            domain = "@audio";
            item = "rtprio";
            type = "-";
            value = "99";
          }
          {
            domain = "@audio";
            item = "nice";
            type = "-";
            value = "-11";
          }
        ];

        environment = {
          etc = modprobeFiles // {
            "sysctl.d/70-cachyos-settings.conf".source =
              "${cachyos-settings}/lib/sysctl.d/70-cachyos-settings.conf";
            "X11/xorg.conf.d/20-touchpad.conf" = lib.mkIf config.services.xserver.enable {
              source = "${cachyos-settings}/share/X11/xorg.conf.d/20-touchpad.conf";
            };
          };

          systemPackages = [ cachyos-settings ];

          # From CachyOS' gaming guide
          sessionVariables = {
            __GL_SHADER_DISK_CACHE_SIZE = "12000000000"; # NVIDIA GPU cache
            MESA_SHADER_CACHE_MAX_SIZE = "12G"; # AMD GPU cache
          };
        };
      };
    };
}
