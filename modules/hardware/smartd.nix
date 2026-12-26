# Disk health monitoring: alerts through ntfy on the server, desktop notifications elsewhere
{
  flake.modules.nixos.smartd =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      inherit (config.modules.nixos) notify;

      # Called as a mailer, for the message without the full `smartctl` report, too long for ntfy
      ntfyMailer = pkgs.writeShellApplication {
        name = "smartd-ntfy";
        runtimeInputs = [
          notify.package
          pkgs.coreutils
        ];
        text = ''
          cat >/dev/null
          printf '%s\n' "$SMARTD_FULLMESSAGE" \
            | ntfy-publish -t "${config.networking.hostName}: $SMARTD_SUBJECT" -p high -g warning
        '';
      };
    in
    {
      services.smartd = {
        enable = true;
        notifications = {
          mail = lib.mkIf notify.enable {
            enable = true;
            mailer = lib.getExe ntfyMailer;
          };
          systembus-notify.enable = !notify.enable;
        };
      };

      modules.nixos.notify.onFailure = [ "smartd" ];
    };
}
