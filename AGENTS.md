# Agent rules

## Environment

- NixOS. There is no system `python`/`python3`: use `uv run script.py`,
  `uv run python -c '...'` or `uvx <tool>`.
- Run any other missing tool with `nix shell nixpkgs#<pkg> -c <cmd>`.
- Run slow commands (big downloads, builds) in the background and say what is running.
  Add a timeout to commands that may never exit.

## This repo

- Layout and the module template: `modules/README.md`. Follow it; don't invent new
  patterns.
- Flakes only see tracked files: `git add` new files before building or evaluating.
- Check a change by building the affected host:
  `nix build .#nixosConfigurations.<host>.config.system.build.toplevel --no-link`
- Format Nix with `nixfmt`, shell with `shfmt -i 2 -ci -bn`.
- Files an app opens through the Flatpak file chooser, or scans itself, must be
  copied from `home.activation` (`install -Dm644`), not symlinked with
  `home.file`/`xdg.*File`. See `modules/external/catppuccin/telegram/default.nix`.
- Read upstream source before setting options, don't guess: the package's store path,
  nixpkgs at the pinned rev (local:
  `nix eval --raw --impure --expr '(builtins.getFlake (toString ./.)).inputs.nixpkgs.outPath'`),
  other inputs at their `flake.lock` rev. Online, fetch single raw files; never repo
  trees or API listings, they overflow the context.

## Style

- Comments: one line, saying why, not what. Use more lines only for workarounds,
  ordering or security constraints.
- Replies: short. No summaries of what the diff already shows.

## Git

- Commit only when asked. Commit straight to `main`; branch and open a PR only for a
  big refactor or when asked.
- Commit subject: `(<scope>) <Change>`, e.g. `(firefox) Offer Firefox for PDFs`.
- After pushing, report the commit and stop. Don't wait on CI.
