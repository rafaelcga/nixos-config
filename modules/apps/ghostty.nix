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
      inherit (osConfig.modules.nixos) fonts;
    in
    {
      options.modules.home-manager.ghostty = {
        enable = lib.mkEnableOption "Enable Ghostty terminal";
      };

      config = lib.mkIf cfg.enable {
        programs.ghostty = {
          enable = true;
          settings = {
            font-family = fonts.monospace.family;
            font-size = fonts.size;
            window-padding-x = 10;
            window-padding-y = 10;
            shell-integration-features = true;
          };
        };
      };
    };
}
