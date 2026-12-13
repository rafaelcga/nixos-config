{
  flake.modules.homeManager.ghostty =
    {
      config,
      lib,
      osConfig,
      ...
    }:
    let
      cfg = config.modules.home-manager.ghostty;
      font = osConfig.modules.nixos.fonts.monospace;
    in
    {
      options.modules.home-manager.ghostty = {
        enable = lib.mkEnableOption "Enable Ghostty terminal";
      };

      config = lib.mkIf cfg.enable {
        programs.ghostty = {
          enable = true;
          settings = {
            font-family = font.family;
            window-padding-x = 10;
            window-padding-y = 10;
            shell-integration-features = true;
          };
        };
      };
    };
}
