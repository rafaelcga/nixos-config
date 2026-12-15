# Agent rules

General NixOS rules (tools, builds, research, style) come from each agent's
user-level instructions, installed by `modules/apps/agents.nix`. These are this
repo's own.

## This repo

- Layout and the module template: `modules/README.md`. Follow it; don't invent new
  patterns.
- Hosts are listed in `modules/flake/meta.nix`; each enables its features in
  `hosts/<host>/default.nix`. Check a change by building every host it touches:
  `nix build .#nixosConfigurations.<host>.config.system.build.toplevel --no-link`.
- Secrets are `sops` files in `secrets/`; `.sops.yaml` is generated, don't edit it.
- Local packages: `pkgs/<name>/package.nix`, listed in `pkgs/default.nix`, used as
  `pkgs.local.<name>`. Update them with `scripts/update_pkgs.sh`.
- Vendored upstream files (`resources/<app>/`): copy them unmodified and name the
  repo, path and rev where they're used.
- Format shell with `shfmt -i 2 -ci -bn`.
- Files an app opens through the Flatpak file chooser, or scans itself, must be
  copied from `home.activation` (`install -Dm644`), not symlinked with
  `home.file`/`xdg.*File`. See `modules/external/catppuccin/telegram/default.nix`.
- Comments: use more than one line only for workarounds, ordering or security
  constraints.

## Git

- Commit straight to `main`; branch and open a PR only for a big refactor or when
  asked.
- Commit subject: `(<scope>) <Change>`, e.g. `(firefox) Offer Firefox for PDFs`.
- After pushing, report the commit and stop. Don't wait on CI.
