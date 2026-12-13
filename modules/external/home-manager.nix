{
  inputs,
  config,
  lib,
  ...
}:
let
  # Every home-manager module
  homeModules = lib.attrValues config.flake.modules.homeManager;
in
{
  flake.modules.nixos.home-manager =
    { config, ... }:
    let
      userName = config.modules.nixos.user.name;
      userConfigPath = ../../homes + "/${userName}@${config.networking.hostName}";
    in
    {
      imports = [ inputs.home-manager.nixosModules.home-manager ];

      home-manager = {
        users.${userName} = {
          imports = homeModules ++ lib.optionals (lib.pathExists userConfigPath) [ userConfigPath ];
          home.stateVersion = config.system.stateVersion;
        };

        useGlobalPkgs = true;
        useUserPackages = true;

        backupFileExtension = "bak";
        overwriteBackup = true;
      };
    };
}
