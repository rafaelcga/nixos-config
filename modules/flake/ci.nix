{ inputs, lib, ... }:
let
  settings = map (host: host.config.nix.settings) (lib.attrValues inputs.self.nixosConfigurations);
  # Plain and `extra-` forms (catppuccin/nix uses the latter)
  every =
    name: lib.unique (lib.concatMap (s: (s.${name} or [ ]) ++ (s."extra-${name}" or [ ])) settings);
in
{
  # CI sets these as NIX_CONFIG, so a cache a module adds reaches it too
  flake.lib.hostCaches = ''
    extra-substituters = ${toString (every "substituters")}
    extra-trusted-public-keys = ${toString (every "trusted-public-keys")}
  '';
}
