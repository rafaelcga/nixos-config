# Edifier MR4 speakers (Monitor mode, trimmers at 0) and an Audio-Technica AT2040 on
# input 1 of a Scarlett 2i2. EasyEffects keeps the previous preset's value for any mode,
# type or model left out, so those are always set.
{ lib, pkgs, ... }:
let
  mkEqualizer =
    inputGain: filters:
    let
      bands = lib.listToAttrs (
        lib.imap0 (
          i: filter:
          lib.nameValuePair "band${toString i}" (
            {
              type = "Bell";
              mode = "APO (DR)";
              slope = "x1";
              gain = 0;
            }
            // filter
          )
        ) filters
      );
    in
    {
      mode = "IIR";
      decramp = "Off";
      input-gain = inputGain;
      num-bands = lib.length filters;
      split-channels = false;
      left = bands;
      right = bands;
    };

  limiter = {
    mode = "Herm Thin";
    oversampling = "None";
    dithering = "None";
    sidechain-type = "Internal";
    threshold = -1;
    gain-boost = false;
  };

  mkSpeakers =
    { inputGain, bassGain }:
    {
      output = {
        blocklist = [ ];
        plugins_order = [
          "equalizer#0"
          "limiter#0"
        ];
        # Only corrects peaks found in both the ASR and Audio Lab Insight measurements on
        # spinorama.org, which disagree elsewhere
        "equalizer#0" = mkEqualizer inputGain [
          {
            type = "Hi-pass"; # The woofers can't play lower
            frequency = 45;
            q = 0.7;
          }
          {
            type = "Lo-shelf";
            frequency = 110;
            gain = bassGain;
            q = 0.7;
          }
          {
            frequency = 620;
            gain = -2;
            q = 4;
          }
          {
            frequency = 12800;
            gain = -2;
            q = 2;
          }
        ];
        "limiter#0" = limiter;
      };
    };
in
{
  services.easyeffects = {
    # DPDFNet's plugin instead of DeepFilterNet's, for the Deep Noise Remover
    package = pkgs.easyeffects.override { deepfilternet = pkgs.local.dpdfnet-ladspa; };

    preset = {
      output = "mr4";
      input = "at2040";
    };

    extraPresets = {
      mr4 = mkSpeakers {
        inputGain = -2;
        bassGain = 2.5;
      };

      mr4-fun = mkSpeakers {
        inputGain = -3.5;
        bassGain = 4;
      };

      at2040.input = {
        blocklist = [ ];
        plugins_order = [
          "stereo_tools#0"
          "deepfilternet#0"
          "equalizer#0"
          "compressor#0"
          "limiter#0"
        ];
        # A mono sum would halve the level and add input 2's noise
        "stereo_tools#0".mode = "LR > LL (Mono Left Channel)";
        "deepfilternet#0" = {
          model = "DPDFNet";
          mono-processing = true; # Both channels are the same here
        };
        "equalizer#0" = mkEqualizer 0 [
          {
            frequency = 300;
            gain = -2;
            q = 1;
          }
          {
            frequency = 4000;
            gain = 2;
            q = 1;
          }
        ];
        "compressor#0" = {
          mode = "Downward";
          threshold = -20;
          ratio = 3;
          attack = 10;
          release = 150;
          makeup = 4;
          hpf-mode = "Off";
          lpf-mode = "Off";
          sidechain = {
            type = "Feed-forward";
            mode = "RMS";
            source = "Middle";
            stereo-split-source = "Left/Right";
          };
        };
        "limiter#0" = limiter;
      };
    };
  };
}
