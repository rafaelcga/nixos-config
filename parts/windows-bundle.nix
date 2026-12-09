{ inputs, lib, ... }:
{
  perSystem =
    { pkgs, ... }:
    let
      # Home whose Zed and Firefox settings are provisioned to unmanaged Windows machines
      hm = inputs.self.nixosConfigurations.fractal.config.home-manager.users.rafael;
      zed = hm.programs.zed-editor;
      firefox = hm.programs.firefox;

      zedTheme = hm.xdg.configFile."zed/themes/catppuccin.json".source or null;
      # Catppuccin stylesheets (modules/nixos/external/catppuccin-firefox.nix)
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

      # Bundle path -> content: built from settings values, not store paths, so that
      # only changes to what is provisioned change the fingerprint
      files = {
        "zed/settings.json" = builtins.toJSON (
          zed.userSettings // { auto_install_extensions = lib.genAttrs zed.extensions (_: true); }
        );
        "firefox/policies.json" = builtins.toJSON { inherit policies; };
        "install.ps1" = builtins.readFile "${inputs.self}/resources/windows/install.ps1";
      }
      // lib.optionalAttrs (zedTheme != null) {
        "zed/themes/catppuccin.json" = builtins.readFile zedTheme;
      }
      // lib.mapAttrs' (name: css: lib.nameValuePair "firefox/chrome/${name}.css" css) firefoxStyles;

      fingerprint = builtins.hashString "sha256" (builtins.toJSON files);
    in
    {
      packages.windows-bundle =
        pkgs.runCommand "windows-bundle"
          {
            nativeBuildInputs = with pkgs; [
              jq
              zip
            ];
            files = builtins.toJSON files;
            passAsFile = [ "files" ];
            passthru = { inherit fingerprint; };
          }
          ''
            mkdir -p bundle $out
            jq -r 'keys[]' "$filesPath" | while IFS= read -r file; do
              mkdir -p "bundle/$(dirname "$file")"
              jq -j --arg f "$file" '.[$f]' "$filesPath" >"bundle/$file"
            done
            # Pretty-print for humans; the fingerprint covers the raw content
            for file in bundle/zed/settings.json bundle/firefox/policies.json; do
              jq . "$file" >"$file.tmp" && mv "$file.tmp" "$file"
            done

            (cd bundle && zip -qrX "$out/windows-bundle.zip" .)
            cp bundle/install.ps1 "$out/"
            echo ${fingerprint} >"$out/fingerprint"
            (cd "$out" && sha256sum windows-bundle.zip install.ps1 >SHA256SUMS)
          '';
    };
}
