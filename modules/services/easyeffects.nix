{
  flake.modules.homeManager.easyeffects =
    { config, lib, ... }:
    let
      cfg = config.modules.home-manager.easyeffects;
    in
    {
      options.modules.home-manager.easyeffects = {
        enable = lib.mkEnableOption "Enable EasyEffects";
      };

      config = lib.mkIf cfg.enable {
        # Works on any hardware; hosts tune theirs with `services.easyeffects` in `homes/`
        services.easyeffects = {
          enable = true;
          preset = lib.mkDefault "default";
          extraPresets.default = {
            output = {
              blocklist = [ ];
              plugins_order = [ "limiter#0" ];
              # Only catches peaks, so the sound is otherwise untouched
              "limiter#0" = {
                mode = "Herm Thin";
                oversampling = "None";
                dithering = "None";
                sidechain-type = "Internal";
                threshold = -1;
                gain-boost = false;
              };
            };
            input = {
              blocklist = [ ];
              plugins_order = [ "rnnoise#0" ];
              "rnnoise#0" = {
                enable-vad = false;
                use-standard-model = true;
                wet = 0;
              };
            };
          };
        };
      };
    };
}
