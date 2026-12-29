{ inputs, lib, ... }:
{
  perSystem =
    { pkgs, ... }:
    let
      # Host whose settings are provisioned to unmanaged Windows machines
      host = inputs.self.nixosConfigurations.fractal.config;
      hm = host.home-manager.users.rafael;
      zed = hm.programs.zed-editor;
      firefox = hm.programs.firefox;

      # modules/external/catppuccin/telegram
      telegramTheme = host.modules.nixos.catppuccin.telegram.theme;
      inherit (host.modules.nixos) fonts;

      # Without the fallback for other hardware
      easyeffectsPresets = lib.optionalAttrs hm.services.easyeffects.enable (
        removeAttrs hm.services.easyeffects.extraPresets [ "default" ]
      );
      waveLinkExporter = "${inputs.self}/resources/windows/wave_link.py";

      zedTheme = hm.xdg.configFile."zed/themes/catppuccin.json".source or null;
      # Catppuccin stylesheets (modules/apps/firefox/catppuccin.nix)
      firefoxStyles = lib.filterAttrs (_: css: css != "") {
        inherit (firefox.profiles.default) userChrome userContent;
      };

      policies = removeAttrs firefox.policies [ "DisableAppUpdate" ] // {
        # Not on the home network (AdGuard Home): Quad9, falling back for captive portals
        DNSOverHTTPS = {
          Enabled = true;
          ProviderURL = "https://dns.quad9.net/dns-query";
          Fallback = true;
          Locked = true;
        };
      };

      # Setting values, not store paths: only changes to what's provisioned change the fingerprint
      files = {
        "zed/settings.json" = builtins.toJSON (
          zed.userSettings // { auto_install_extensions = lib.genAttrs zed.extensions (_: true); }
        );
        "firefox/policies.json" = builtins.toJSON { inherit policies; };
        "terminal/catppuccin.json" = builtins.toJSON terminalFragment;
        "windows/colors.json" = builtins.toJSON windowsColors;
        "install.ps1" = builtins.readFile "${inputs.self}/resources/windows/install.ps1";
      }
      // lib.optionalAttrs (zedTheme != null) {
        "zed/themes/catppuccin.json" = builtins.readFile zedTheme;
      }
      // lib.mapAttrs' (name: css: lib.nameValuePair "firefox/chrome/${name}.css" css) firefoxStyles
      # Read before policies apply. No skeleton UI: it flashes stock colours
      // lib.optionalAttrs (firefoxStyles != { }) {
        "firefox/user.js" = lib.concatLines (
          lib.mapAttrsToList (name: value: "user_pref(${builtins.toJSON name}, ${builtins.toJSON value});") (
            firefox.profiles.default.settings // { "browser.startup.preXulSkeletonUI" = false; }
          )
        );
      };

      # Catppuccin's flavor and accent, as on NixOS
      inherit (host.catppuccin) flavor accent sources;
      flavorData = (lib.importJSON "${sources.palette}/palette.json").${flavor};
      palette = lib.mapAttrs (_: color: color.hex) flavorData.colors;

      # Windows Terminal fragment; a `colorScheme` in settings.json still wins
      schemeName = "Catppuccin ${flavorData.name}";
      terminalFragment = {
        schemes = [
          (with palette; {
            name = schemeName;
            background = base;
            foreground = text;
            cursorColor = rosewater;
            selectionBackground = surface2;
            black = surface1;
            purple = pink;
            cyan = teal;
            white = subtext1;
            brightBlack = surface2;
            brightRed = red;
            brightGreen = green;
            brightYellow = yellow;
            brightBlue = blue;
            brightPurple = pink;
            brightCyan = teal;
            brightWhite = subtext0;
            inherit
              red
              green
              yellow
              blue
              ;
          })
        ];
        # Windows PowerShell, Command Prompt and PowerShell 7
        profiles =
          map
            (guid: {
              updates = guid;
              colorScheme = schemeName;
            })
            [
              "{61c54bbd-c2c6-5271-96e7-009a87ff44bf}"
              "{0caa0dad-35be-5f56-a8ff-afceeeaa6101}"
              "{574e775e-4f2a-5b96-ac1e-a2962a402336}"
            ];
      };

      # Windows puts text on Light 2 (dark mode) or Dark 1 (light mode): those are the accent itself
      windowsColors =
        let
          accentHex = palette.${accent};
          channel = hex: i: lib.fromHexString (builtins.substring (1 + 2 * i) 2 hex);
          mix =
            other: percent:
            "#"
            +
              lib.concatMapStrings
                (
                  i:
                  lib.fixedWidthString 2 "0" (
                    lib.toLower (
                      lib.toHexString ((channel accentHex i * percent + channel other i * (100 - percent)) / 100)
                    )
                  )
                )
                [
                  0
                  1
                  2
                ];
        in
        {
          inherit (flavorData) dark;
          accentPalette = [
            (mix "#ffffff" 50)
            accentHex
            accentHex
            accentHex
            accentHex
            (mix "#000000" 60)
            (mix "#000000" 35)
            palette.overlay0
          ];
        };

      # Made at build time; fingerprinted by what they hold or are made from
      built = {
        telegram = telegramTheme.content;
      }
      // lib.optionalAttrs fonts.enable {
        fonts = "${fonts.sansSerif.family} ${fonts.sansSerif.package.name}";
      }
      // lib.optionalAttrs (easyeffectsPresets != { }) {
        wave-link = {
          presets = easyeffectsPresets;
          exporter = builtins.readFile waveLinkExporter;
        };
      };

      # With this file, which packs them
      fingerprint = builtins.hashString "sha256" (
        builtins.toJSON (files // built) + builtins.readFile ./windows-bundle.nix
      );

      # EasyEffects' LSP Plugins: the workflow builds the same release for Windows
      lsp = {
        inherit (pkgs.lsp-plugins) version;
        inherit (pkgs.lsp-plugins.src) url;
        sha256 = builtins.convertHash {
          hash = pkgs.lsp-plugins.src.outputHash;
          hashAlgo = "sha256";
          toHashFormat = "base16";
        };
      };
    in
    {
      packages.windows-bundle =
        pkgs.runCommand "windows-bundle"
          {
            nativeBuildInputs = with pkgs; [
              jq
              python3
              zip
            ];
            files = builtins.toJSON files;
            easyeffects = builtins.toJSON easyeffectsPresets;
            passAsFile = [
              "files"
              "easyeffects"
            ];
            passthru = { inherit fingerprint lsp; };
          }
          ''
            mkdir -p bundle $out
            jq -r 'keys[]' "$filesPath" | while IFS= read -r file; do
              mkdir -p "bundle/$(dirname "$file")"
              jq -j --arg f "$file" '.[$f]' "$filesPath" >"bundle/$file"
            done
            # Pretty-print for humans; the fingerprint covers the raw content
            find bundle -name '*.json' | while IFS= read -r file; do
              jq . "$file" >"$file.tmp" && mv "$file.tmp" "$file"
            done

            install -Dm644 ${telegramTheme} "bundle/telegram/${telegramTheme.name}"
            ${lib.optionalString fonts.enable ''
              # Static TrueType if possible: Windows apps list variable fonts unevenly
              dir=${fonts.sansSerif.package}/share/fonts/truetype
              [[ -d "$dir" ]] || dir=${fonts.sansSerif.package}/share/fonts/opentype
              mkdir -p bundle/fonts
              find "$dir" -maxdepth 1 -type f \( -name '*.ttf' -o -name '*.otf' \) ! -name '*\[*' \
                -exec cp -t bundle/fonts {} +
              [[ -n "$(ls bundle/fonts)" ]]
            ''}
            ${lib.optionalString (easyeffectsPresets != { }) ''
              mkdir -p easyeffects/{input,output}
              jq -r 'to_entries[] | .key as $name | .value | keys[] | [., $name] | @tsv' "$easyeffectsPath" |
                while IFS=$'\t' read -r source name; do
                  jq --arg n "$name" '.[$n]' "$easyeffectsPath" >"easyeffects/$source/$name.json"
                done
              python3 -I ${waveLinkExporter} easyeffects bundle/wave-link
            ''}

            (cd bundle && zip -qrX "$out/windows-bundle.zip" .)
            cp bundle/install.ps1 "$out/"
            echo ${fingerprint} >"$out/fingerprint"
            (cd "$out" && sha256sum windows-bundle.zip install.ps1 >SHA256SUMS)
          '';
    };
}
