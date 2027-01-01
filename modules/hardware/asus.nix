{
  flake.modules.nixos.asus =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      cfg = config.modules.nixos.asus;

      # It needs every field without a default, or it ignores the file: no charge limit, and Performance on AC
      initialConfig = pkgs.writeText "asusd.ron" ''
        (
            charge_control_end_threshold: 80,
            base_charge_control_end_threshold: 80,
            disable_nvidia_powerd_on_battery: true,
            ac_command: "",
            bat_command: "",
            platform_profile_linked_epp: true,
            platform_profile_on_battery: Quiet,
            change_platform_profile_on_battery: true,
            platform_profile_on_ac: Balanced,
            change_platform_profile_on_ac: true,
            profile_quiet_epp: Power,
            profile_balanced_epp: BalancePerformance,
            profile_custom_epp: Performance,
            profile_performance_epp: Performance,
            ac_profile_tunings: {},
            dc_profile_tunings: {},
            armoury_settings: {},
        )
      '';
    in
    {
      options.modules.nixos.asus = {
        enable = lib.mkEnableOption "control of ASUS laptops (lights, fans, power profiles, charge limit) with ROG Control Center and `asusctl`";
      };

      config = lib.mkIf cfg.enable {
        assertions = [
          {
            assertion = !config.modules.nixos.battery.enable;
            message = "asus: disable `battery`, as asusd sets the charge limit";
          }
        ];

        programs.rog-control-center.enable = true; # With `asusd`

        # Its `autoStart` opens the window
        environment.systemPackages = [
          (pkgs.makeAutostartItem {
            name = "org.opengamingcollective.rog-control-center";
            package = pkgs.asusctl;
            appendExtraArgs = [
              "--autostart"
              "--background"
            ];
          })
        ];

        systemd = {
          tmpfiles.settings.asus = {
            # Only created if missing, unlike `services.asusd.asusdConfig`: the app saves its settings there
            "/etc/asusd/asusd.ron".C = {
              mode = "0644";
              argument = toString initialConfig;
            };
            # UPower's saved switch for its own charge limit, which it would apply on every boot
            "/var/lib/upower/charging-threshold-status"."f+".argument = "0";
          };

          services = {
            asusd = {
              path = [ config.systemd.package ]; # To stop and start nvidia-powerd
              after = [
                "systemd-tmpfiles-resetup.service" # Else a rebuild may start it without its config
                "system76-power.service" # Sets Balanced when it starts
              ];
            };
            # To apply GPU settings when shutting down
            asus-shutdown.path = [
              config.systemd.package
              pkgs.kmod
            ];
          };
        };
      };
    };
}
