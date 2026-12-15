{
  flake.modules.nixos.virt-manager =
    {
      config,
      lib,
      ...
    }:
    let
      userName = config.modules.nixos.user.name;
      cfg = config.modules.nixos.virt-manager;
    in
    {
      options.modules.nixos.virt-manager = {
        enable = lib.mkEnableOption "Enable virt-manager";
      };

      config = lib.mkIf cfg.enable {
        programs.virt-manager.enable = true;

        virtualisation = {
          libvirtd.enable = true;
          spiceUSBRedirection.enable = true;
        };
        users.groups.libvirtd.members = [ userName ];
        networking.firewall.trustedInterfaces = [ "virbr0" ]; # Enables VM networking

        # The system libvirtd, without adding it by hand on first start
        home-manager.users.${userName} = {
          dconf.settings = {
            "org/virt-manager/virt-manager/connections" = {
              autoconnect = [ "qemu:///system" ];
              uris = [ "qemu:///system" ];
            };
          };
        };
      };
    };
}
