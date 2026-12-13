{
  inputs,
  config,
  lib,
  ...
}:
let
  mkNixosSystem =
    hostName: host:
    let
      hostDir = ../../hosts + "/${hostName}";
      hardwareConfig = hostDir + "/hardware-configuration.nix";
    in
    lib.nixosSystem {
      # Every NixOS module (`flake.modules.nixos`) and the host's own. No specialArgs:
      # the modules read top-level values from these options
      modules = lib.attrValues config.flake.modules.nixos ++ [
        hostDir
        # `config` is the top-level one here: this module doesn't take NixOS's
        (
          { pkgs, ... }:
          {
            imports = lib.optionals (lib.pathExists hardwareConfig) [ hardwareConfig ];

            networking.hostName = hostName;

            modules.nixos.user.name = host.user;
            users.users.${host.user} = config.users.${host.user} or { };

            lib.local = import ../../lib/utils.nix { inherit lib; };

            boot.kernelPackages = pkgs."linuxPackages_${lib.replaceString "." "_" config.linuxVersion}";

            system.stateVersion = config.stateVersion;

            nixpkgs = {
              hostPlatform = host.system;
              config.allowUnfree = true;
              overlays = [ config.flake.overlays.default ];
            };
          }
        )
      ];
    };
in
{
  # `flake.modules.<class>.<name>`: every file's NixOS and home-manager modules
  imports = [ inputs.flake-parts.flakeModules.modules ];

  flake.nixosConfigurations = lib.mapAttrs mkNixosSystem config.hosts;
}
