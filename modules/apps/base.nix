{
  flake.modules.homeManager.base =
    {
      lib,
      pkgs,
      osConfig,
      ...
    }:
    let
      usesNvidia = lib.elem "nvidia" osConfig.modules.nixos.graphics.vendors;
      hasDesktop = osConfig.services.graphical-desktop.enable;
    in
    {
      programs = {
        git = {
          enable = true;
          settings = {
            user = {
              name = "rafaelcga";
              email = "68070715+rafaelcga@users.noreply.github.com";
            };
            pull.rebase = true;
          };
        };
        difftastic.git.enable = true;

        fish = {
          enable = true;
          interactiveShellInit = "set -g fish_greeting";
        };

        atuin = {
          enable = true;
          enableFishIntegration = true;
        };

        btop = {
          enable = true;
          package = if usesNvidia then pkgs.btop-cuda else pkgs.btop;
        };

        # Module rather than package so catppuccin/nix themes it; key bindings left off
        fzf = {
          enable = true;
          enableFishIntegration = false;
        };

        # Loads a project's dev shell on `cd`; only the desktops are developed on
        direnv = lib.mkIf hasDesktop {
          enable = true;
          enableGitIntegration = true;
          config.global = {
            hide_env_diff = true; # A dev shell exports dozens of variables
            warn_timeout = "1m"; # Over the default 5s, which a first `use flake` easily exceeds
          };
        };

        gh.enable = true;
        jq.enable = true;
        micro.enable = true;
        fastfetch.enable = true;
      };

      home.packages = with pkgs; [ tree ];
    };
}
