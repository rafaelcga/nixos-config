# Fleet data, as top-level options: every flake-parts module reads it from `config`
{ lib, ... }:
let
  hostOpts = {
    options = {
      user = lib.mkOption {
        type = lib.types.str;
        description = "The host's user (a name in `users`)";
      };

      system = lib.mkOption {
        type = lib.types.str;
        default = "x86_64-linux";
        description = "The host's platform";
      };
    };
  };
in
{
  options = {
    hosts = lib.mkOption {
      type = lib.types.attrsOf (lib.types.submodule hostOpts);
      default = { };
      description = "NixOS hosts, configured in `hosts/<name>`: one nixosConfigurations entry each";
    };

    users = lib.mkOption {
      type = with lib.types; attrsOf (attrsOf anything);
      default = { };
      description = "Users, by name: settings merged into `users.users.<name>` on their hosts";
    };

    linuxVersion = lib.mkOption {
      type = lib.types.str;
      description = "Kernel series of every host (`linuxPackages_<version>`)";
    };

    stateVersion = lib.mkOption {
      type = lib.types.str;
      description = "`system.stateVersion` of every host";
    };
  };

  config = {
    users = {
      rafael = {
        description = "Rafa Giménez";
      };
    };

    hosts = {
      fractal.user = "rafael";
      beelink.user = "rafael";
      thinker.user = "rafael";
      striker.user = "rafael";
    };

    linuxVersion = "7.3";
    # Raised only by scripts/update_state_version.sh, in the reviewed update PR
    stateVersion = "27.05";
  };
}
