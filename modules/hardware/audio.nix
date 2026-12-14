{
  flake.modules.nixos.audio =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      userName = config.modules.nixos.user.name;
      cfg = config.modules.nixos.audio;
    in
    {
      options.modules.nixos.audio = {
        enable = lib.mkEnableOption "Enable audio through PipeWire";

        sampleRate = lib.mkOption {
          type = lib.types.int;
          default = 48000;
          description = "Default audio sample rate in Hz";
        };

        bufferSize = lib.mkOption {
          type = lib.types.int;
          default = 256;
          description = "Default buffer size (quantum, in samples); apps like DAWs may request down to 64";
        };
      };

      config = lib.mkIf cfg.enable {
        security.rtkit.enable = true;
        # JACK apps (DAWs) via `pw-jack <app>`
        environment.systemPackages = [ pkgs.pipewire.jack ];
        users.users.${userName}.extraGroups = [ "audio" ];

        # Realtime priority and locked memory for JACK/PipeWire clients (DAWs)
        security.pam.loginLimits = [
          {
            domain = "@audio";
            item = "rtprio";
            type = "-";
            value = "95";
          }
          {
            domain = "@audio";
            item = "memlock";
            type = "-";
            value = "unlimited";
          }
        ];

        # Lower scheduling latency than the default lazy preemption, at a small throughput cost
        boot.kernelParams = lib.mkIf (!config.boot.isContainer) [ "preempt=full" ];

        services.pipewire = {
          enable = true;
          alsa.enable = true;
          alsa.support32Bit = true;
          pulse.enable = true;

          wireplumber.extraConfig.bluetoothEnhancements = lib.mkIf config.hardware.bluetooth.enable {
            "monitor.bluez.properties" = {
              "bluez5.enable-sbc-xq" = true;
              "bluez5.enable-msbc" = true;
              "bluez5.enable-hw-volume" = true;
              "bluez5.roles" = [
                "hsp_hs"
                "hsp_ag"
                "hfp_hf"
                "hfp_ag"
              ];
            };
          };

          extraConfig.pipewire."92-recording" = {
            "context.properties" = {
              "default.clock.rate" = cfg.sampleRate;
              # Follows the project's rate instead of resampling
              "default.clock.allowed-rates" = [
                44100
                48000
                88200
                96000
              ];
              "default.clock.quantum" = cfg.bufferSize;
              "default.clock.min-quantum" = 64;
              "default.clock.max-quantum" = 2048;
            };
          };
        };
      };
    };
}
