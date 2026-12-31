{
  flake.modules.nixos.battery =
    { config, lib, ... }:
    let
      cfg = config.modules.nixos.battery;
    in
    {
      options.modules.nixos.battery = {
        enable = lib.mkEnableOption "the battery's charge limit (80% on most laptops), for its lifespan";
      };

      config = lib.mkIf cfg.enable {
        services.upower.enable = lib.mkDefault true;

        # UPower's saved switch, as COSMIC's doesn't support ThinkPads. Only created if missing, so this
        # lasts: `busctl call org.freedesktop.UPower /org/freedesktop/UPower/devices/battery_BAT0
        # org.freedesktop.UPower.Device EnableChargeThreshold b false`
        systemd.tmpfiles.settings.battery."/var/lib/upower/charging-threshold-status".f.argument = "1";
      };
    };
}
