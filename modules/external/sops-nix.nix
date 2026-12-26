{ inputs, ... }:
{
  flake.modules.nixos.sops-nix =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      inherit (config.networking) hostName;
      cfg = config.modules.nixos.sops-nix;

      # Each host only decrypts its own file and `common.yaml` (see scripts/update_sops.sh)
      secretsDir = "${inputs.self}/secrets";
      hostSecretsName = "${hostName}.yaml";
      hostSecretsPath = "${secretsDir}/${hostSecretsName}";
      hostKeyPubPath = "${inputs.self}/hosts/${hostName}/ssh_host_ed25519_key.pub";

      # `builtins.path` stores only this file; "${inputs.self}/..." would hash the repo
      storeSecretsFile =
        name:
        builtins.path {
          inherit name;
          path = "${secretsDir}/${name}";
        };
    in
    {
      imports = [ inputs.sops-nix.nixosModules.sops ];

      options.modules.nixos.sops-nix = {
        hostKeyFile = lib.mkOption {
          type = lib.types.str;
          default = "/etc/ssh/ssh_host_ed25519_key";
          readOnly = true;
          description = ''
            SSH host key used as this host's age identity. Its public half must be
            enrolled in `hosts/<host>/ssh_host_ed25519_key.pub`
          '';
        };

        commonSopsFile = lib.mkOption {
          type = lib.types.path;
          default = storeSecretsFile "common.yaml";
          readOnly = true;
          description = ''
            Secrets file readable by every host. Set it as `sopsFile` of secrets
            shared by all hosts; the rest come from `secrets/<host>.yaml`
          '';
        };
      };

      config = {
        assertions = [
          {
            assertion = lib.pathExists hostKeyPubPath && lib.pathExists hostSecretsPath;
            message = ''
              Host '${hostName}' is not enrolled for sops: expected
              hosts/${hostName}/ssh_host_ed25519_key.pub and secrets/${hostName}.yaml.
              Run `scripts/enroll_host.sh -n ${hostName} ...`.
            '';
          }
        ];

        sops = {
          defaultSopsFile = storeSecretsFile hostSecretsName;
          # Only the host key: never a personal key on the machine
          age.sshKeyPaths = [ cfg.hostKeyFile ];
          gnupg.sshKeyPaths = [ ];
          # Shared by Caddy and the containers behind it (URLs, DNS records)
          secrets."web_domain".sopsFile = cfg.commonSopsFile;
        };

        # For editing secrets: sops reads ~/.ssh/id_ed25519 directly
        environment.systemPackages = with pkgs; [
          age
          sops
          ssh-to-age
        ];
      };
    };
}
