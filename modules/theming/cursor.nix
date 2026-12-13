{
  flake.modules.nixos.cursor =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      cfg = config.modules.nixos.cursor;
    in
    {
      options.modules.nixos.cursor = {
        enable = lib.mkEnableOption "Enable cursor theming";

        name = lib.mkOption {
          type = lib.types.str;
          default = "Adwaita";
          description = "Cursor theme name";
        };

        package = lib.mkOption {
          type = lib.types.package;
          default = pkgs.adwaita-icon-theme;
          description = "Cursor theme package";
        };

        size = lib.mkOption {
          type = lib.types.int;
          default = 24;
          description = "Cursor size";
        };
      };

      config = lib.mkIf cfg.enable {
        xdg.icons.fallbackCursorThemes = [ cfg.name ];

        environment = {
          systemPackages = [ cfg.package ];

          # Via PAM, so desktop apps match shells (HM's sessionVariables only reach shells)
          sessionVariables = {
            XCURSOR_THEME = cfg.name;
            XCURSOR_SIZE = toString cfg.size;
          };

          # KWin reads kcminputrc, not the env: lock it (`[$i]`) over System Settings
          etc."xdg/kcminputrc" = lib.mkIf config.modules.nixos.plasma.enable {
            text = ''
              [Mouse]
              cursorTheme[$i]=${cfg.name}
              cursorSize[$i]=${toString cfg.size}
            '';
          };
        };
      };
    };

  # The user's cursor is the system's
  flake.modules.homeManager.cursor =
    { lib, osConfig, ... }:
    let
      cfg = osConfig.modules.nixos.cursor;
    in
    {
      home.pointerCursor = lib.mkIf cfg.enable {
        inherit (cfg) name package size;
        enable = true;
        dotIcons.enable = true;
        x11.enable = true;
        gtk.enable = true;
      };
    };
}
