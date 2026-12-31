# Agent rules

This repo's own rules. The general ones (tools, builds, research, style) are in each
agent's user-level instructions, written by `modules/apps/agents.nix`.

## This repo

- Layout and the module template: `modules/README.md`. Follow it; don't invent new
  patterns.
- Hosts are listed in `modules/flake/meta.nix`; each enables its features in
  `hosts/<host>/default.nix`. Check a change by building every host it touches:
  `nix build .#nixosConfigurations.<host>.config.system.build.toplevel --no-link`.
- A new host only builds once enrolled: the user runs `scripts/enroll_host.sh`, which
  needs their SSH passphrase.
- Never run `scripts/local_install.sh`, `scripts/remote_install.sh`, `disko` or
  `nixos-install`, not even to test: they erase disks.
- Secrets are `sops` files in `secrets/`; `.sops.yaml` is generated, don't edit it.
- Local packages: `pkgs/<name>/package.nix`, listed in `pkgs/default.nix`, used as
  `pkgs.local.<name>`. Update them with `scripts/update_pkgs.sh`.
- Packages broken in nixpkgs wait for the upstream fix: report its PR or issue, don't add
  an override or overlay, nor build its PR unless asked. Only fix the ones in `pkgs/`.
- Vendored upstream files (`resources/<app>/`): copy them unmodified and name the
  repo, path and rev where they're used.
- Files an app opens through the Flatpak file chooser, or scans itself: copy them from
  `home.activation` (`install -Dm644`), don't symlink them with `home.file`/`xdg.*File`.
  See `modules/external/catppuccin/telegram/default.nix`.
- After changing the CSP of an app with a service worker (SoulSync), tell the user to clear
  the site's data: the worker keeps the old CSP, even after a hard reload.

## Git

- Before committing, run `scripts/lint.sh`. Format shell with `shfmt -i 2 -ci -bn -w`.
- Commit straight to `main`; branch and open a PR only for a big refactor or when
  asked. Every host installs what's pushed there once CI passes; never push to `deployed`.
- Commit subject: `(<scope>) <Change>`, e.g. `(firefox) Offer Firefox for PDFs`.
- After pushing, report the commit and stop. Don't wait on CI.
