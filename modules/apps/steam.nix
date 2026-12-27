{
  flake.modules.nixos.steam =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      cursor = config.modules.nixos.cursor;
      cfg = config.modules.nixos.steam;
    in
    {
      options.modules.nixos.steam = {
        enable = lib.mkEnableOption "Enable Steam";

        protonWayland.enable = lib.mkOption {
          type = lib.types.bool;
          default = false;
          example = true;
          description = "Enable Wayland driver for Proton";
        };

        preferNonDefaultGpu = lib.mkOption {
          type = lib.types.bool;
          default = true;
          example = false;
          description = ''
            Keep PrefersNonDefaultGPU in steam.desktop; games inherit Steam's GPU.
            The default GPU is the one driving the displays: keep true when that
            is the iGPU (laptops), set false when monitors are on the dGPU.
          '';
        };
      };

      config = lib.mkIf cfg.enable {
        hardware.steam-hardware.enable = true; # Steam controllers and such
        # Proton uses it when present, but nothing autoloads it
        boot.kernelModules = lib.mkIf (!config.boot.isContainer) [ "ntsync" ];
        programs.steam = {
          enable = true;
          package = lib.mkIf (!cfg.preferNonDefaultGpu) (
            pkgs.steam.override {
              steam-unwrapped = pkgs.steam-unwrapped.overrideAttrs (old: {
                postInstall = (old.postInstall or "") + ''
                  sed -i '/^PrefersNonDefaultGPU=/d; /^X-KDE-RunOnDiscreteGpu=/d' \
                    $out/share/applications/steam.desktop
                '';
              });
            }
          );
          remotePlay.openFirewall = true;
          extraPackages =
            with pkgs;
            [
              libxcursor
              libxi
              libxinerama
              libxscrnsaver
              libpng
              libpulseaudio
              libvorbis
              stdenv.cc.cc.lib # Provides libstdc++.so.6
              libkrb5
              keyutils
            ]
            ++ lib.optionals cursor.enable [
              cursor.package
            ];
        };

        # Proton CachyOS/GE variables
        environment.sessionVariables = lib.mkMerge [
          {
            # Upscaling
            PROTON_DLSS_UPGRADE = 1;
            PROTON_NVIDIA_LIBS = 1;
            PROTON_NVIDIA_LIBS_NO_32BIT = 1; # Slow or crashing on RTX 4000 and 5000
            PROTON_FSR4_UPGRADE = 1;
            PROTON_XESS_UPGRADE = 1;
            # Compositor
            PROTON_NO_WM_DECORATION = 1;
          }
          (lib.mkIf cfg.protonWayland.enable {
            PROTON_ENABLE_WAYLAND = 1;
          })
        ];
      };
    };
}
