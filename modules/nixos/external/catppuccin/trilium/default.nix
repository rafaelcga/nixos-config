{
  config,
  lib,
  pkgs,
  ...
}:
let
  inherit (config.catppuccin) flavor accent;
  cfg = config.modules.nixos.containers.services.trilium;

  inherit (config.modules.nixos.catppuccin) palette;
  hex = name: palette.colors.${name}.hex;

  # Over the Next theme, its own variables remapped to the flavor (`catppuccin.py`):
  # follows the release's stylesheets, as the official port (legacy theme) doesn't
  themeBase = if palette.dark then "next-dark" else "next-light";
  remapped =
    pkgs.runCommand "trilium-catppuccin-${flavor}.css" { nativeBuildInputs = [ pkgs.python3 ]; }
      ''
        python3 -I ${./catppuccin.py} \
          ${pkgs.local.trilium-stylesheets}/share/trilium-stylesheets/theme-${themeBase}.css \
          ${config.catppuccin.sources.palette}/palette.json ${flavor} >$out
      '';
  # The accent, and the style guide's selection (overlay 2 at 25%)
  overrides = pkgs.writeText "trilium-catppuccin-overrides.css" ''
    :root:root {
      --link-color: ${hex accent};
      --link-hover-background: ${hex accent}24;
      --link-selection-outline-color: ${hex accent}85;
      --input-focus-outline-color: ${hex accent}91;
      --selection-background-color: ${hex "overlay2"}40;
    }
  '';
  css = pkgs.concatText "trilium-catppuccin.css" [
    remapped
    overrides
  ];

  # Themes are notes: kept as a fixed note through ETAPI, logged in with the services
  # password (no 2FA). Picked once as "Catppuccin" in Options > Appearance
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

      # A label with a fixed ID, created or brought to the value
      label() {
        local id=$1 name=$2 value=$3 current
        if ! current=$(api GET "attributes/$id" 2>/dev/null); then
          jq -n --arg attributeId "$id" --arg noteId "$note" --arg name "$name" --arg value "$value" \
            '{$attributeId, $noteId, type: "label", $name, $value}' |
            json POST attributes >/dev/null
        elif [[ $(jq -r .value <<<"$current") != "$value" ]]; then
          jq -n --arg value "$value" '{$value}' | json PATCH "attributes/$id" >/dev/null
        fi
      }
      label catppuccinThemeLabel appTheme catppuccin
      label catppuccinThemeBase appThemeBase ${themeBase}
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
