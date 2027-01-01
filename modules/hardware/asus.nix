{
  flake.modules.nixos.asus =
    { config, lib, ... }:
    let
      cfg = config.modules.nixos.asus;
    in
    {
      options.modules.nixos.asus = {
        enable = lib.mkEnableOption "control of ASUS laptops' keyboard lights and fans (ROG Control Center and `asusctl`)";
      };

      config = lib.mkIf cfg.enable {
        programs.rog-control-center.enable = true; # With `asusd`

        # Only for lights and fans, which it saves in other files: by default it also lifts the battery's
        # charge limit, and sets the power profile and the CPU's preference, COSMIC's job, when (un)plugged.
        # It needs every field, or it falls back to those defaults. Rewritten on every boot
        services.asusd.asusdConfig.text = ''
          (
              charge_control_end_threshold: ${if config.modules.nixos.battery.enable then "80" else "100"},
              base_charge_control_end_threshold: 0, // Nothing to restore after a full charge
              disable_nvidia_powerd_on_battery: false,
              ac_command: "",
              bat_command: "",
              platform_profile_linked_epp: false,
              platform_profile_on_battery: Quiet,
              change_platform_profile_on_battery: false,
              platform_profile_on_ac: Balanced,
              change_platform_profile_on_ac: false,
              profile_quiet_epp: Power,
              profile_balanced_epp: BalancePerformance,
              profile_custom_epp: Performance,
              profile_performance_epp: Performance,
              ac_profile_tunings: {},
              dc_profile_tunings: {},
              armoury_settings: {},
          )
        '';
      };
    };
}
