# For coding agents on other hosts to check services and logs. No sudo: it isn't in wheel
{ inputs, ... }:
{
  flake.modules.nixos.agent-access =
    { config, lib, ... }:
    let
      cfg = config.modules.nixos.agent-access;
      inherit (config.modules.nixos) networking home-vpn;

      # Those also allowed through the firewall (modules/system/networking.nix)
      sourceSubnets = [ networking.lanSubnet ] ++ lib.optional home-vpn.enable home-vpn.network.subnet;

      # `name` first, so this host's config isn't forced
      remoteHosts = lib.filterAttrs (
        name: host: name != config.networking.hostName && host.config.modules.nixos.agent-access.enable
      ) inputs.self.nixosConfigurations;
    in
    {
      options.modules.nixos.agent-access = {
        enable = lib.mkEnableOption "SSH access for coding agents" // {
          default = true;
        };

        user = lib.mkOption {
          type = lib.types.str;
          default = "agent";
          readOnly = true;
          description = "User agents log in as";
        };

        keyFile = lib.mkOption {
          type = lib.types.str;
          default = "~/.ssh/agent_ed25519";
          readOnly = true;
          description = "Private key of the agents, on the hosts they run on";
        };

        address = lib.mkOption {
          type = lib.types.str;
          # Without a static IP, its mDNS name
          default =
            if networking.staticIp != null then networking.staticIp else "${config.networking.hostName}.local";
          readOnly = true;
          description = "Address agents reach this host at";
        };

        remoteAddresses = lib.mkOption {
          type = lib.types.attrsOf lib.types.str;
          default = lib.mapAttrs (_: host: host.config.modules.nixos.agent-access.address) remoteHosts;
          readOnly = true;
          internal = true;
          description = "`address` of each other host letting agents in";
        };

        authorizedKeys = lib.mkOption {
          type = lib.types.listOf lib.types.str;
          default = [
            "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIHgZi98lEa4OO7lFxYWiBIu2oXoQDVwWTZdIXSMnTM4V agent@fractal"
          ];
          description = "Public keys of the agents (`<keyFile>.pub` on their hosts)";
        };
      };

      config = lib.mkMerge [
        {
          # Agents can't answer ssh's prompt to trust a new host
          programs.ssh.knownHosts = lib.mapAttrs (name: address: {
            hostNames = [ address ];
            publicKeyFile = ../../hosts + "/${name}/ssh_host_ed25519_key.pub";
          }) cfg.remoteAddresses;
        }
        (lib.mkIf cfg.enable {
          assertions = [
            {
              assertion = cfg.authorizedKeys != [ ] && lib.all (lib.hasPrefix "ssh-ed25519 ") cfg.authorizedKeys;
              message = "agent-access: set `authorizedKeys` to the agents' ed25519 public keys";
            }
          ];

          users.users.${cfg.user} = {
            # Else, being first by name, it takes UID 1000 on a new host: the login screen's default
            isSystemUser = true;
            group = cfg.user;
            description = "Coding agents (read-only)";
            home = "/home/${cfg.user}";
            createHome = true;
            useDefaultShell = true; # ssh runs its commands through it
            # Locked: the key is the only way in, and there's nothing to authenticate with
            hashedPassword = "!";
            # The whole journal, including the containers'
            extraGroups = [ "systemd-journal" ];
            # LAN and home VPN only; `restrict`: no forwarding, agent, X11 or PTY
            openssh.authorizedKeys.keys = map (
              key: ''from="${lib.concatStringsSep "," sourceSubnets}",restrict ${key}''
            ) cfg.authorizedKeys;
          };
          users.groups.${cfg.user} = { };
        })
      ];
    };
}
