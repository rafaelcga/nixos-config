{ inputs, ... }:
{
  # Local packages (`pkgs.local.<name>`) and overrides of nixpkgs ones
  flake.overlays.default =
    final: prev:
    import "${inputs.self}/pkgs" {
      pkgs = final;
      inherit prev;
    };

  perSystem =
    { pkgs, system, ... }:
    let
      flakePkgs = import "${inputs.self}/pkgs" { inherit pkgs; };
    in
    {
      _module.args.pkgs = import inputs.nixpkgs {
        inherit system;
        config.allowUnfree = true;
      };

      packages =
        flakePkgs.local
        // removeAttrs flakePkgs [ "local" ]
        // {
          # iets under Nix's command names, falling back to Nix; CI puts it on PATH
          nix-classic =
            inputs.iets.lib.mkClassic pkgs inputs.iets.packages.${system}.default
              pkgs.nixVersions.latest;
        };
    };
}
