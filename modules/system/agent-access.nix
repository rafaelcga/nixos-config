# agent-access: a key-only `agent` user that coding agents on other hosts log in as,
# to check services and logs. No sudo: it isn't in wheel (`sudo-rs.execWheelOnly`)
{
  flake.modules.nixos.agent-access =
    { config, lib, ... }:
    let
      cfg = config.modules.nixos.agent-access;
      inherit (config.modules.nixos) networking home-vpn;

      # Those also allowed through the firewall (modules/system/networking.nix)
      sourceSubnets = [ networking.lanSubnet ] ++ lib.optional home-vpn.enable home-vpn.network.subnet;
    in
    {
      options.modules.nixos.agent-access = {
        enable = lib.mkEnableOption "SSH access for coding agents";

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

        authorizedKeys = lib.mkOption {
          type = lib.types.listOf lib.types.str;
          default = [ ];
          example = [ "ssh-ed25519 AAAA... agent@fractal" ];
          description = "Public keys of the agents (`<keyFile>.pub` on their hosts)";
        };
      };

      config = lib.mkIf cfg.enable {
        assertions = [
          {
            assertion = cfg.authorizedKeys != [ ] && lib.all (lib.hasPrefix "ssh-ed25519 ") cfg.authorizedKeys;
            message = "agent-access: set `authorizedKeys` to the agents' ed25519 public keys";
          }
        ];

        users.users.${cfg.user} = {
          isNormalUser = true;
          description = "Coding agents (read-only)";
          # Locked: the key is the only way in, and there's nothing to authenticate with
          hashedPassword = "!";
          # The whole journal, including OCI containers' (journald driver) and nspawn
          # containers' own (group-readable in their root)
          extraGroups = [ "systemd-journal" ];
          # LAN and home VPN only; `restrict`: no forwarding, agent, X11 or PTY
          openssh.authorizedKeys.keys = map (
            key: ''from="${lib.concatStringsSep "," sourceSubnets}",restrict ${key}''
          ) cfg.authorizedKeys;
        };
      };
    };
}
