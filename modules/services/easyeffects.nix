{
  flake.modules.homeManager.easyeffects =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      cfg = config.modules.home-manager.easyeffects;

      # Only catches peaks, so the sound is otherwise untouched
      limiter = {
        mode = "Herm Thin";
        oversampling = "None";
        dithering = "None";
        sidechain-type = "Internal";
        threshold = -1;
        gain-boost = false;
      };
    in
    {
      options.modules.home-manager.easyeffects = {
        enable = lib.mkEnableOption "Enable EasyEffects";
      };

      config = lib.mkIf cfg.enable {
        # Works on any hardware; hosts tune theirs with `services.easyeffects` in `homes/`
        services.easyeffects = {
          enable = true;
          # DPDFNet's plugin instead of DeepFilterNet's, for the Deep Noise Remover
          package = pkgs.easyeffects.override { deepfilternet = pkgs.local.dpdfnet-ladspa; };
          # Not a single name: that becomes `--load-preset`, which EasyEffects (8.3.3) ignores when it starts
          preset = {
            input = lib.mkDefault "default";
            output = lib.mkDefault "default";
          };
          extraPresets.default = {
            output = {
              blocklist = [ ];
              plugins_order = [ "limiter#0" ];
              "limiter#0" = limiter;
            };
            input = {
              blocklist = [ ];
              plugins_order = [
                "deepfilternet#0"
                "limiter#0"
              ];
              "deepfilternet#0" = {
                model = "DPDFNet";
                mono-processing = true; # Averages both channels, so one on either side is still heard
              };
              "limiter#0" = limiter;
            };
          };
        };
      };
    };
}
