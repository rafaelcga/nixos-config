{
  flake.modules.nixos.notify =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      cfg = config.modules.nixos.notify;
      ntfy = config.modules.nixos.containers.services.ntfy;

      publish = pkgs.writeShellApplication {
        name = "ntfy-publish";
        runtimeInputs = [ pkgs.curl ];
        text = ''
          usage() {
            echo "Usage: ntfy-publish [-t title] [-p priority] [-g tags] [-T topic] < message" >&2
            exit 1
          }

          title="" priority="default" tags="" topic=${lib.escapeShellArg cfg.topic}
          while getopts "t:p:g:T:" opt; do
            case "$opt" in
              t) title="$OPTARG" ;;
              p) priority="$OPTARG" ;;
              g) tags="$OPTARG" ;;
              T) topic="$OPTARG" ;;
              *) usage ;;
            esac
          done

          curl --fail --silent --show-error --retry 5 --retry-delay 10 --retry-connrefused \
            -H "Authorization: Bearer $(<${lib.escapeShellArg cfg.tokenFile})" \
            -H "Title: $title" -H "Priority: $priority" -H "Tags: $tags" \
            --data-binary @- "${cfg.url}/$topic"
        '';
      };

      # Instance: the failed unit. Muted for `cfg.muteFor`, as crash loops would flood the phone
      notifyFailure = pkgs.writeShellApplication {
        name = "notify-failure";
        runtimeInputs = [
          publish
          pkgs.coreutils
          config.systemd.package
        ];
        text = ''
          stamp="$STATE_DIRECTORY/$1"
          if [[ -f $stamp ]] && (($(date +%s) - $(stat -c %Y "$stamp") < ${toString cfg.muteFor})); then
            echo "Already notified about $1 recently, muted"
            exit 0
          fi

          {
            journalctl --unit "$1" --lines 15 --no-pager --output cat
            echo
            echo "Further failures of $1 are muted for ${toString (cfg.muteFor / 60)} min."
          } | ntfy-publish -t "${config.networking.hostName}: $1 failed" -p high -g warning
          # Last: a failure that couldn't be published isn't muted
          touch "$stamp"
        '';
      };
    in
    {
      options.modules.nixos.notify = {
        enable = lib.mkOption {
          type = lib.types.bool;
          default = ntfy.enable;
          defaultText = lib.literalExpression "config.modules.nixos.containers.services.ntfy.enable";
          description = "Publish server notifications to the ntfy container";
        };

        topic = lib.mkOption {
          type = lib.types.str;
          default = config.networking.hostName;
          description = "Default ntfy topic";
        };

        package = lib.mkOption {
          type = lib.types.package;
          default = publish;
          readOnly = true;
          internal = true;
          description = "The `ntfy-publish` command";
        };

        url = lib.mkOption {
          type = lib.types.str;
          default = ntfy.url;
          readOnly = true;
          internal = true;
          description = "ntfy server URL, over the container bridge";
        };

        tokenFile = lib.mkOption {
          type = lib.types.str;
          default = config.sops.secrets."ntfy/token".path;
          readOnly = true;
          internal = true;
          description = "File with the publishing token";
        };

        muteFor = lib.mkOption {
          type = lib.types.ints.positive;
          default = 3600;
          description = "Seconds after a failure notification during which the same unit stays quiet";
        };

        onFailure = lib.mkOption {
          type = lib.types.listOf lib.types.str;
          default = [ ];
          example = [ "nixos-upgrade" ];
          description = "Services (without `.service`) that publish a notification when they fail";
        };
      };

      config = lib.mkIf cfg.enable {
        environment.systemPackages = [ publish ];

        systemd.services = lib.mkMerge [
          {
            "notify-failure@" = {
              description = "Publish the failure of %i to ntfy";
              serviceConfig = {
                Type = "oneshot";
                StateDirectory = "notify-failure";
                ExecStart = "${lib.getExe notifyFailure} %i";
              };
            };
          }
          (lib.genAttrs cfg.onFailure (_: {
            onFailure = [ "notify-failure@%n.service" ];
          }))
        ];
      };
    };
}
