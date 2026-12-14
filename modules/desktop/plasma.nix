{
  flake.modules.nixos.plasma =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      cfg = config.modules.nixos.plasma;
      inherit (config.modules.nixos) fonts;
      # Qt 6's font string: family, point size, then Qt's defaults (normal weight). Sizes
      # are Plasma's (10 and 8 in Noto Sans, 10 in Hack) a point up: Atkinson Hyperlegible
      # Next's x-height is 0.496 em to Noto Sans's 0.536, Monaspace Neon's 0.513 to
      # Hack's 0.547
      qtFont = font: size: "${font.family},${toString size},-1,5,400,0,0,0,0,0,0,0,0,0,0,1";
    in
    {
      options.modules.nixos.plasma = {
        enable = lib.mkEnableOption "Enable KDE Plasma desktop";

        x11AppsScaleThemselves = lib.mkOption {
          type = lib.types.bool;
          default = false;
          description = ''
            How legacy (Xwayland) applications are scaled, i.e. System Settings >
            Display & Monitor > Legacy Applications (X11):
            - `true`: apply scaling themselves (sharp, but only for apps honouring `Xft.dpi`)
            - `false`: scaled by the system (correct size, but blurry on fractional scales)

            The setting is locked, so it can't be changed from System Settings.
          '';
        };
      };

      config = lib.mkIf cfg.enable {
        services = {
          desktopManager.plasma6.enable = true;
          displayManager.plasma-login-manager.enable = true;
        };
        hardware.bluetooth.enable = true;

        environment = {
          plasma6.excludePackages = with pkgs.kdePackages; [
            kate
            okular
            konsole
            discover
          ];

          # System-wide KDE defaults; `[$i]` locks a key over ~/.config/kdeglobals and the
          # GUI. Konsole is excluded above, so `Terminal=true` apps use Ghostty
          etc."xdg/kdeglobals".text = ''
            [General]
            TerminalApplication=ghostty
            TerminalService=com.mitchellh.ghostty.desktop
            ${lib.optionalString fonts.enable ''
              font=${qtFont fonts.sansSerif 11}
              fixed=${qtFont fonts.monospace 11}
              menuFont=${qtFont fonts.sansSerif 11}
              toolBarFont=${qtFont fonts.sansSerif 11}
              smallestReadableFont=${qtFont fonts.sansSerif 9}
            ''}
            [KScreen]
            XwaylandClientsScale[$i]=${lib.boolToString cfg.x11AppsScaleThemselves}
            ${lib.optionalString fonts.enable ''

              [WM]
              activeFont=${qtFont fonts.sansSerif 11}
            ''}
          '';
        };
      };
    };
}
