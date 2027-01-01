{ inputs, ... }:
{
  flake.modules.nixos.catppuccin =
    {
      config,
      lib,
      ...
    }:
    let
      inherit (config.catppuccin) flavor accent;
      cfg = config.modules.nixos.catppuccin;
    in
    {
      # Themes catppuccin/nix doesn't cover: the other files here
      imports = [ inputs.catppuccin.nixosModules.catppuccin ];

      options.modules.nixos.catppuccin = {
        themeName = lib.mkOption {
          type = lib.types.str;
          default = "Catppuccin-${lib.toSentenceCase flavor}-${lib.toSentenceCase accent}";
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

      config = {
        catppuccin = {
          enable = true;
          # Upstream warns while it's left to its default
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
