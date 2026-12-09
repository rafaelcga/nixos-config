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
    { pkgs, ... }:
    let
      flakePkgs = import "${inputs.self}/pkgs" { inherit pkgs; };
    in
    {
      packages = flakePkgs.local // removeAttrs flakePkgs [ "local" ];
    };
}
