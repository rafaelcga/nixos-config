{
  inputs,
  config,
  lib,
  userName,
  ...
}:
let
  cfg = config.modules.nixos.sonora;
in
{
  options.modules.nixos.sonora = {
    enable = lib.mkEnableOption "Enable the Sonora music streaming client";
  };

  config = lib.mkIf cfg.enable {
    # Upstream CI's builds of the flake's `stable` branch
    nix.settings = {
      substituters = [ "https://sonora.cachix.org" ];
      trusted-substituters = [ "https://sonora.cachix.org" ];
      trusted-public-keys = [ "sonora.cachix.org-1:qbPeDsvZPbwUWHpQS5Oe0bjz5oHAVscHem+MCzwrc9Q=" ];
    };

    home-manager.users.${userName} = {
      imports = [ inputs.sonora.homeManagerModules.default ];
      programs.sonora.enable = true;
    };
  };
}
