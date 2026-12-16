{
  flake.modules.homeManager.easyeffects =
    { config, lib, ... }:
    let
      cfg = config.modules.home-manager.easyeffects;

      # Perfect EQ: gain (dB) by band frequency (Hz), the same on both channels
      gains = {
        "32" = 4;
        "64" = 2;
        "125" = 1;
        "250" = 0;
        "500" = -1;
        "1000" = -2;
        "2000" = 0;
        "4000" = 2;
        "8000" = 3;
        "16000" = 3;
      };
      frequencies = lib.sort lib.lessThan (map lib.toInt (lib.attrNames gains));
      bands = lib.listToAttrs (
        lib.imap0 (
          i: frequency:
          lib.nameValuePair "band${toString i}" {
            inherit frequency;
            gain = gains.${toString frequency};
            mode = "RLC (BT)";
            mute = false;
            q = 1.504760237537245; # EasyEffects' one-octave default
            slope = "x1";
            solo = false;
            type = "Bell";
          }
        ) frequencies
      );
    in
    {
      options.modules.home-manager.easyeffects = {
        enable = lib.mkEnableOption "Enable EasyEffects with Perfect EQ preset";
      };

      config = lib.mkIf cfg.enable {
        services.easyeffects = {
          enable = true;
          preset = "perfect-eq-and-mic";
          extraPresets = {
            "perfect-eq-and-mic" = {
              output = {
                blocklist = [ ];
                plugins_order = [ "equalizer" ];
                equalizer = {
                  input-gain = -2;
                  output-gain = 0;
                  mode = "IIR";
                  num-bands = lib.length frequencies;
                  split-channels = false;
                  left = bands;
                  right = bands;
                };
              };
              input = {
                blocklist = [ ];
                plugins_order = [
                  "rnnoise#0"
                  "stereo_tools#0"
                ];
                "rnnoise#0" = {
                  bypass = false;
                  enable-vad = false;
                  input-gain = 0;
                  model-name = "\"\"";
                  output-gain = 0;
                  release = 20;
                  use-standard-model = true;
                  vad-thres = 30;
                  wet = 0;
                };
                "stereo_tools#0" = {
                  balance-in = 0;
                  balance-out = 0;
                  bypass = false;
                  delay = 0;
                  dry = -100;
                  input-gain = 0;
                  middle-level = 0;
                  middle-panorama = 0;
                  mode = "LR > L+R (Mono Sum L+R)";
                  mutel = false;
                  muter = false;
                  output-gain = 0;
                  phasel = false;
                  phaser = false;
                  sc-level = 1;
                  side-balance = 0;
                  side-level = 0;
                  softclip = false;
                  stereo-base = 0;
                  stereo-phase = 0;
                  wet = 0;
                };
              };
            };
          };
        };
      };
    };
}
