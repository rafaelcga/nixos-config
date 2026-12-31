<div align="center">
<img alt="NixOS" src="resources/splash/nix-snowflake-rainbow-pastel.svg" width="140px"/>

# NixOS Config

My [NixOS](https://nixos.org/) configuration, using
[`flake-parts`](https://github.com/hercules-ci/flake-parts),
[`home-manager`](https://github.com/nix-community/home-manager),
[`sops-nix`](https://github.com/Mic92/sops-nix) and
[`disko`](https://github.com/nix-community/disko).

</div>

> [!IMPORTANT]
> This configuration is not meant to be cloned and built as-is: it depends on my
> secrets and declarative disk partitioning, so it **_will_** break your install.
> Feel free to use it as a reference, or fork it and adapt it to your heart's content.

## Install

Each host lives in `hosts/<hostname>`. Both install scripts partition the disks with
`disko` and install the host's SSH host key, which is its only `sops-nix` identity.

### Secrets

Each host can only decrypt `secrets/common.yaml` and its own `secrets/<hostname>.yaml`,
using its SSH host key (enrolled in `hosts/<hostname>/ssh_host_ed25519_key.pub`). The
admins in `secrets/admins.txt` can decrypt everything with `sops`, straight from
`~/.ssh/id_ed25519`. `.sops.yaml` is generated: don't edit it by hand.

```sh
./scripts/enroll_host.sh -n <hostname> -s <ssh destination>  # enroll a running host
./scripts/enroll_host.sh -n <hostname> -g <dir>              # generate a key for a new install
./scripts/update_sops.sh  # after editing secrets/admins.txt
./scripts/rotate_service_password.sh  # new shared password for the services (all 3 secrets)
./scripts/diff_secrets.sh  # which secrets changed in the last commit (no values shown)
```

### Local (from a NixOS ISO)

On a machine that can edit the secrets, generate and enroll the host key, then commit
and push:

```sh
./scripts/enroll_host.sh -n <hostname> -g /path/to/usb
```

Then, on the target:

```sh
./scripts/local_install.sh -n <hostname> -k /path/to/usb/ssh_host_ed25519_key
```

This also generates `hardware-configuration.nix` for the machine before installing, and
checks that the configuration evaluates before erasing the disks.
Delete the key from the USB drive afterwards.

### Remote (over SSH, with [`nixos-anywhere`](https://github.com/nix-community/nixos-anywhere))

```sh
./scripts/remote_install.sh -n <hostname> <user@host>  # generates and enrolls a host key
./scripts/remote_install.sh -n <hostname> -k <host_key> <user@host>  # reuses one
./scripts/remote_install.sh -n <hostname> -t  # dry run in a VM
```

Commit and push the enrollment afterwards.

### Alongside Windows

A disk with `windowsSize` in `disko.disks` gets a partition for Windows next to the NixOS
one. Installing NixOS **wipes the whole disk**, so Windows goes second:

1. Turn off Secure Boot, as `systemd-boot` isn't signed for it, and install NixOS as above.
2. Boot the Windows installer and choose the partition of that size (100 GB on `thinker`).
   Don't delete or format any other: the 1 GB system partition is shared with NixOS.
3. Windows puts itself first in the boot order: choose "Linux Boot Manager" in the
   firmware's boot menu (F12 on ThinkPads), then move it back to the top in its setup.
   `systemd-boot` lists Windows by itself.
4. NixOS keeps the hardware clock in UTC. Make Windows do the same with the settings
   installer, in PowerShell, accepting its request for admin rights, then restart it:

   ```powershell
   irm https://github.com/rafaelcga/nixos-config/releases/download/windows-latest/install.ps1 | iex
   ```

### After the first boot

Regenerate the hardware configuration on the new system, then commit and push it:

```sh
./scripts/generate_hardware.sh  # defaults to the current hostname
```

## Maintenance

Once the system is deployed, use [`nh`](https://github.com/nix-community/nh) to
rebuild and update it.

Every host upgrades itself shortly after booting, and at 04:00 if it's on. It downloads the
system that CI built for it from the last commit on `main` whose builds pass, listed in the
[`systems`](https://github.com/rafaelcga/nixos-config/releases/tag/systems) release. The
`deployed` branch points to that commit: don't push to it by hand.

- Desktops get a notification after an upgrade, which tells if it needs a reboot.
- A new kernel waits for the next reboot. Only hosts with `upgrade.reboot` do it by themselves.
- After switching or rolling back by hand, a host stays as it is until the next deployment.
- `sudo systemctl start nixos-upgrade` upgrades now; `journalctl -u nixos-upgrade` tells what it did.

```sh
./scripts/lint.sh  # formatting and lints, as in CI
```
