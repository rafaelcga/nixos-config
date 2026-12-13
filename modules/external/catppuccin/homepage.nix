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
      inherit (config.modules.nixos.catppuccin) palette;

      # The pastel Nix logo, served by Homepage as a static file (path literal: only it
      # becomes a build input)
      logo = ../../../resources/splash/nix-snowflake-rainbow-pastel.svg;
      logoPath = "/nix-pastel.svg";

      # The official userstyle (styles dark mode only)
      userstyle = "${
        pkgs.local.catppuccin-userstyles.override {
          styles = [ "homepage" ];
          inherit flavor accent;
        }
      }/share/catppuccin-userstyles/homepage.css";

      # Under it, the flavor mapped onto Homepage's 50-900 theme shades: covers what the
      # userstyle leaves out, and light flavors
      rgb =
        name:
        lib.concatMapStringsSep " " toString (lib.attrVals [ "r" "g" "b" ] palette.colors.${name}.rgb);
      # Light to dark; the dark theme uses 800 as background, the light one 50
      shades =
        if palette.dark then
          [
            "text"
            "subtext1"
            "subtext0"
            "overlay2"
            "overlay1"
            "surface2"
            "surface1"
            "surface0"
            "base"
            "crust"
          ]
        else
          [
            "base"
            "mantle"
            "crust"
            "surface1"
            "overlay0"
            "overlay2"
            "subtext0"
            "subtext1"
            "text"
            "text"
          ];
      shadesCss = pkgs.writeText "homepage-catppuccin.css" ''
        /* Doubled class outranks the built-in .theme-gray */
        .theme-gray.theme-gray {
        ${
          lib.concatStrings (
            lib.zipListsWith (step: name: "  --color-${toString step}: ${rgb name};\n") (
              [ 50 ] ++ lib.genList (i: (i + 1) * 100) 9
            ) shades
          )
        }  /* Group icons (iconStyle = gradient) */
          --color-logo-start: ${rgb accent};
          --color-logo-stop: ${rgb accent};
        }

        /* The device's sans-serif and monospace (the system's, on NixOS) */
        :root:root {
          --font-sans: sans-serif;
          --font-mono: monospace;
        }

        [role="tab"][aria-selected="true"] {
          color: rgb(${rgb accent});
        }
      '';
    in
    {
      config = lib.mkIf config.modules.nixos.containers.services.homepage.enable {
        containers.homepage.config =
          { config, pkgs, ... }:
          {
            services.homepage-dashboard = {
              # The cached package plus the logo, not rebuilt. Next.js serves public/ from
              # server.js's directory: the package is linked with server.js copied, and the
              # wrapper's path to it rewritten (same name, so same length)
              package =
                let
                  stock = pkgs.homepage-dashboard;
                in
                pkgs.runCommand stock.name { inherit (stock) meta; } ''
                  cp -rs --no-preserve=mode ${stock} $out
                  cp --remove-destination ${stock}/share/homepage/server.js $out/share/homepage/
                  cp ${logo} $out/share/homepage/public${logoPath}

                  cp --remove-destination ${stock}/bin/homepage $out/bin/
                  sed -i "s|${stock}|$out|g" $out/bin/homepage
                  grep -qF "$out/share/homepage/server.js" $out/bin/homepage
                '';

              widgets = lib.mkBefore [ { logo.icon = logoPath; } ];

              settings = {
                theme = if palette.dark then "dark" else "light";
                color = "gray"; # Recolored by the shades above
              };
            };

            # `customCSS` only takes a string: the theme (a build output) goes in front of it
            environment.etc."homepage-dashboard/custom.css".source = lib.mkForce (
              pkgs.concatText "homepage-custom.css" [
                userstyle
                shadesCss
                (pkgs.writeText "homepage-layout.css" config.services.homepage-dashboard.customCSS)
              ]
            );
          };
      };
    };
}
