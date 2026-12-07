{
  # `nix fmt`: nixfmt over the whole tree
  perSystem =
    { pkgs, ... }:
    {
      formatter = pkgs.nixfmt-tree;
    };
}
