{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.modules.nixos.catppuccin;
in
{
  config = lib.mkIf config.modules.nixos.papirus.enable {
    modules.nixos.papirus.package = pkgs.catppuccin-papirus-folders.override {
      inherit (cfg) accent flavor;
    };
  };
}
