{
  flake.modules.nixos.catppuccin =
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

      # Over the Next theme, from the release's stylesheets (`catppuccin.py`): its colour
      # variables remapped to the flavor, its saturating backdrops toned down, the accent.
      # The official port only covers the legacy theme
      themeBase = if palette.dark then "next-dark" else "next-light";
      css =
        pkgs.runCommand "trilium-catppuccin-${flavor}.css" { nativeBuildInputs = [ pkgs.python3 ]; }
          ''
            python3 -I ${./catppuccin.py} \
              ${pkgs.local.trilium-stylesheets}/share/trilium-stylesheets \
              ${config.catppuccin.sources.palette}/palette.json ${flavor} ${accent} ${themeBase} >$out
          '';

      # Selected, with Trilium's bundled Catppuccin for code blocks (highlight.js) and code
      # notes (CodeMirror). Per instance, not synced
      options = {
        theme = "catppuccin";
        # The theme's fonts, not the font options'
        overrideThemeFonts = "false";
        codeBlockThemeMatchesApp = "false";
        codeBlockTheme = "default:catppuccin-${flavor}";
        codeNoteThemeMatchesApp = "false";
        codeNoteTheme = "default:catppuccin-${flavor}";
      };

      # Themes are notes: kept as a fixed note through ETAPI; options go through a session.
      # Both log in with the services password (no 2FA)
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
          password=${config.sops.secrets."passwords/services".path}
          note=catppuccinTheme
          jar=$RUNTIME_DIRECTORY/cookies

          for _ in $(seq 60); do
            curl --silent --fail --max-time 5 "$url/api/health-check" >/dev/null && break
            sleep 5
          done

          token=$(
            jq -n --rawfile password "$password" \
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

          # A session, with the CSRF token the options API asks for
          request() {
            curl --fail-with-body --silent --show-error --max-time 60 --cookie "$jar" --cookie-jar "$jar" "$@"
          }
          printf '%s' "$(<"$password")" |
            request -o /dev/null --data-urlencode password@- "$url/login"
          csrf=$(request "$url/bootstrap" | jq -er .csrfToken)
          trap 'api POST auth/logout >/dev/null; request -X POST -H "x-csrf-token: $csrf" -o /dev/null "$url/logout"' EXIT

          current=$(request "$url/api/options")
          while IFS=$'\t' read -r name value; do
            if [[ $(jq -r --arg name "$name" '.[$name]' <<<"$current") != "$value" ]]; then
              request -X PUT -H "x-csrf-token: $csrf" -o /dev/null \
                "$url/api/options/$name/$(jq -rn --arg value "$value" '$value | @uri')"
              echo "Set $name to $value"
            fi
          done < <(jq -r 'to_entries[] | [.key, .value] | @tsv' <<<${lib.escapeShellArg (builtins.toJSON options)})
        '';
      };
    in
    {
      config = lib.mkIf cfg.enable {
        # On every container start, and when the theme changes
        systemd.services.trilium-catppuccin = {
          description = "Keep Trilium's Catppuccin theme note and options";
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
            RuntimeDirectory = "trilium-catppuccin";
            RuntimeDirectoryMode = "0700";
            UMask = "0077";
          };
        };
      };
    };
}
