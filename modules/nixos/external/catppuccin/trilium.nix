{
  config,
  lib,
  pkgs,
  ...
}:
let
  inherit (config.catppuccin) flavor accent;
  cfg = config.modules.nixos.containers.services.trilium;

  css = "${pkgs.local.catppuccin-trilium-notes}/share/catppuccin-trilium-notes/${flavor}/catppuccin-${flavor}-${accent}.css";

  # Themes are notes: the port's, kept as a fixed note through ETAPI, logged in with
  # the services password (no 2FA). Picked once as "Catppuccin" in Options > Appearance
  sync = pkgs.writeShellApplication {
    name = "trilium-catppuccin";
    runtimeInputs = with pkgs; [
      coreutils
      curl
      diffutils
      jq
    ];
    text = ''
      url=${lib.escapeShellArg cfg.url}
      css=${lib.escapeShellArg css}
      note=catppuccinTheme
      label=catppuccinThemeLabel

      for _ in $(seq 60); do
        curl --silent --fail --max-time 5 "$url/api/health-check" >/dev/null && break
        sleep 5
      done

      token=$(
        jq -n --rawfile password ${config.sops.secrets."passwords/services".path} \
          '{password: ($password | rtrimstr("\n")), tokenName: "Catppuccin theme sync"}' |
          curl --fail-with-body --silent --show-error --max-time 60 \
            -H "Content-Type: application/json" --data-binary @- "$url/etapi/auth/login" |
          jq -er .authToken
      )

      api() {
        local method=$1 path=$2
        shift 2
        curl --fail-with-body --silent --show-error --max-time 60 -X "$method" \
          -H "Authorization: $token" "$url/etapi/$path" "$@"
      }
      json() { api "$@" -H "Content-Type: application/json" --data-binary @-; }
      exists() {
        [[ $(curl --silent --max-time 60 -o /dev/null -w '%{http_code}' \
          -H "Authorization: $token" "$url/etapi/$1") == 200 ]]
      }
      # Each login is a stored token
      trap 'api POST auth/logout >/dev/null' EXIT

      if ! exists "notes/$note"; then
        jq -n --arg noteId "$note" --rawfile content "$css" \
          '{$noteId, parentNoteId: "root", title: "Catppuccin", type: "code", mime: "text/css", $content}' |
          json POST create-note >/dev/null
        echo "Created the theme note"
      # Only on change: each write can save a revision
      elif ! cmp -s "$css" <(api GET "notes/$note/content"); then
        api PUT "notes/$note/content" -H "Content-Type: text/plain" --data-binary @"$css"
        echo "Updated the theme note"
      fi

      if ! exists "attributes/$label"; then
        jq -n --arg attributeId "$label" --arg noteId "$note" \
          '{$attributeId, $noteId, type: "label", name: "appTheme", value: "catppuccin"}' |
          json POST attributes >/dev/null
      fi
    '';
  };
in
{
  config = lib.mkIf cfg.enable {
    # On every container start, and when the theme changes
    systemd.services.trilium-catppuccin = {
      description = "Keep Trilium's Catppuccin theme note";
      # Logs in with the password it sets
      after = [
        cfg.unitName
        "trilium-password.service"
      ];
      wants = [ "trilium-password.service" ];
      partOf = [ cfg.unitName ];
      # The container unit reruns it on restarts; the target starts it on switches, which
      # start new units only through active targets
      wantedBy = [
        cfg.unitName
        "multi-user.target"
      ];
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
        ExecStart = lib.getExe sync;
      };
    };
  };
}
