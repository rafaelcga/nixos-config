Dendritic layout: every file here is a flake-parts module, imported automatically with
[import-tree](https://github.com/vic/import-tree) (except paths containing `/_`). Each
one configures a feature for every class it touches, through
`flake.modules.<class>.<name>` (`nixos`, `homeManager`):

- Every host imports all `flake.modules.nixos`, and its user all
  `flake.modules.homeManager`; `enable` options decide what's on
- Files of one feature may share a name (`containers`, `catppuccin`, `firefox`...):
  their modules merge
- `flake/`: flake outputs, the fleet's data (`flake/meta.nix`: `hosts`, `users`,
  versions) and the host builder (`flake/nixos.nix`)

Outside this tree: `hosts/<host>/` and `homes/<user>@<host>/` (per-host and per-user
settings, plain modules), `pkgs/` and `lib/`.

No `specialArgs`: modules take `inputs` and the top-level `config` from the file's
arguments; in NixOS, `config.modules.nixos.user.name`, `config.networking.hostName`
and `config.lib.local` (`lib/utils.nix`).

Template (`<group>/<name>.nix`):

```nix
{ inputs, ... }:
{
  flake.modules.nixos.name =
    { config, lib, ... }:
    let
      cfg = config.modules.nixos.name;
    in
    {
      imports = [ inputs.some-flake.nixosModules.default ]; # If needed

      options.modules.nixos.name = {
        enable = lib.mkEnableOption "Toggle module";

        optionName = lib.mkOption {
          type = lib.types.bool;
          default = false;
          example = true;
          description = "A bool option";
        };
      };

      config = lib.mkIf cfg.enable { };
    };

  # If the feature touches home-manager: the system's settings through `osConfig`
  flake.modules.homeManager.name =
    { lib, osConfig, ... }:
    lib.mkIf osConfig.modules.nixos.name.enable { };
}
```
