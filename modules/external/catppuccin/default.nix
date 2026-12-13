{ inputs, ... }:
{
  flake.modules.nixos.catppuccin =
    {
      config,
      lib,
      ...
    }:
    let
      localLib = config.lib.local;
      inherit (config.catppuccin) flavor accent;
      cfg = config.modules.nixos.catppuccin;
    in
    {
      # Themes catppuccin/nix doesn't cover: the other files here
      imports = [ inputs.catppuccin.nixosModules.catppuccin ];

      options.modules.nixos.catppuccin = {
        themeName =
          let
            upperFlavor = localLib.capitalizeFirst flavor;
            upperAccent = localLib.capitalizeFirst accent;
          in
          lib.mkOption {
            type = lib.types.str;
            default = "Catppuccin-${upperFlavor}-${upperAccent}";
            readOnly = true;
          };

        colorScheme = lib.mkOption {
          type = lib.types.str;
          default = lib.replaceStrings [ "-" ] [ "" ] cfg.themeName;
          readOnly = true;
        };

        palette = lib.mkOption {
          type = lib.types.attrs;
          default = (lib.importJSON "${config.catppuccin.sources.palette}/palette.json").${flavor};
          readOnly = true;
          description = "The flavor's palette: `dark` and `colors.<name>.{hex,rgb}`";
        };
      };

      # Upstream's `flavor`/`accent` are the settings. `autoEnable` is set explicitly:
      # catppuccin/nix warns while it's left to its default
      config = {
        catppuccin = {
          enable = true;
          autoEnable = true;
          flavor = lib.mkDefault "frappe";
          accent = lib.mkDefault "teal";
          # System-level: the daemon ignores user caches (only root is trusted)
          cache.enable = true;
        };
      };
    };

  # The user's flavor and accent are the system's
  flake.modules.homeManager.catppuccin =
    { osConfig, ... }:
    {
      imports = [ inputs.catppuccin.homeModules.catppuccin ];

      catppuccin = {
        enable = true;
        autoEnable = true;
        inherit (osConfig.catppuccin) flavor accent;
      };
    };
}
