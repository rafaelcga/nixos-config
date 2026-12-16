{
  flake.modules.nixos.user =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      cfg = config.modules.nixos.user;
    in
    {
      options.modules.nixos.user = {
        name = lib.mkOption {
          type = lib.types.str;
          description = "The host's user, set from the top-level `hosts` in modules/flake/nixos.nix";
        };

        shell = lib.mkOption {
          type = lib.types.enum [
            "bash"
            "fish"
          ];
          default = "fish";
          description = "User login shell";
        };
      };

      config = {
        programs.${cfg.shell}.enable = true;
        environment.shells = [ pkgs.${cfg.shell} ];

        # `mkpasswd` hash, root-only (read by activation). Mutable users (the default) only
        # get it on account creation: on existing hosts, use `passwd`
        sops.secrets."passwords/user" = {
          sopsFile = config.modules.nixos.sops-nix.commonSopsFile;
          neededForUsers = true;
        };

        # Also gets the top-level `users.<name>` settings (modules/flake/nixos.nix)
        users.users.${cfg.name} = {
          shell = pkgs.${cfg.shell};
          isNormalUser = true;
          hashedPasswordFile = config.sops.secrets."passwords/user".path;
          extraGroups = [ "wheel" ];
        };

        # Memory-safe sudo, same CLI and sudoers rules; only wheel can even run it
        security.sudo-rs = {
          enable = true;
          execWheelOnly = true;
        };

        # XDG Base Directory
        environment.sessionVariables = {
          XDG_CONFIG_HOME = "$HOME/.config";
          XDG_CACHE_HOME = "$HOME/.cache";
          XDG_DATA_HOME = "$HOME/.local/share";
          XDG_STATE_HOME = "$HOME/.local/state";
        };
      };
    };
}
