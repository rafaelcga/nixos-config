{
  inputs,
  lib,
  flakeMeta,
  ...
}:
let
  mkNixosSystem =
    hostName: _:
    let
      userName = flakeMeta.hosts.${hostName}.user;
    in
    lib.nixosSystem {
      modules = [
        "${inputs.self}/overlays"
        "${inputs.self}/modules/nixos"
        "${inputs.self}/hosts"
      ];
      specialArgs = {
        inherit
          inputs
          flakeMeta
          hostName
          userName
          ;
        localLib = import "${inputs.self}/lib/utils.nix" { inherit lib; };
      };
    };
in
{
  flake.nixosConfigurations = lib.mapAttrs mkNixosSystem flakeMeta.hosts;
}
