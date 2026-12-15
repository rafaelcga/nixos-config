# Agent rules

## Environment

- NixOS. There is no system `python`/`python3`: use `uv run script.py`,
  `uv run python -c '...'` or `uvx <tool>`.
- Run any other missing tool with `nix shell nixpkgs#<pkg> -c <cmd>`, one-off checks
  and previews included; don't build a throwaway derivation just to run something.
- Run slow commands (big downloads, builds) in the background and say what is running.
  Add a timeout to commands that may never exit.
- Don't repeat a command or search whose result is already known; move on.
- Put throwaway files (scratch scripts, renders, downloads, logs) in a fresh
  `mktemp -d` dir, never in the repo; use `mktemp -d -p /var/tmp` for large ones,
  since `/tmp` is RAM-backed.

## This repo

- Layout and the module template: `modules/README.md`. Follow it; don't invent new
  patterns.
- Flakes only see tracked files: `git add` new files before building or evaluating.
- Hosts are listed in `modules/flake/meta.nix`; each enables its features in
  `hosts/<host>/default.nix`. Check a change by building every host it touches:
  `nix build .#nixosConfigurations.<host>.config.system.build.toplevel --no-link`.
  `--dry-run` it first: if a big package will be built from source, not just your
  new derivations, find a cheaper route (e.g. patch its wrapper or output instead of
  overriding its inputs).
- Building is the check: never `nixos-rebuild`, activate a configuration or restart
  services; the user deploys.
- Secrets are `sops` files in `secrets/`: never decrypt or print them, and don't edit
  the generated `.sops.yaml`. Say which secret is needed; the user adds it.
- Local packages: `pkgs/<name>/package.nix`, listed in `pkgs/default.nix`, used as
  `pkgs.local.<name>`. Update them with `scripts/update_pkgs.sh`.
- Vendored upstream files (`resources/<app>/`): copy them unmodified and name the
  repo, path and rev where they're used.
- In builders, everything kept must land under `$out`; store paths are read-only, so
  stream them (`sed ... src >$out/file`) rather than edit them in place.
- Format Nix with `nixfmt`, shell with `shfmt -i 2 -ci -bn`.
- Files an app opens through the Flatpak file chooser, or scans itself, must be
  copied from `home.activation` (`install -Dm644`), not symlinked with
  `home.file`/`xdg.*File`. See `modules/external/catppuccin/telegram/default.nix`.

## Research

- Decide from source code, not memory or docs alone. Before setting an option or
  picking a workaround, read:
  - the module that defines the option: nixpkgs at the pinned rev (local:
    `nix eval --raw --impure --expr '(builtins.getFlake (toString ./.)).inputs.nixpkgs.outPath'`),
    home-manager and other inputs at their `flake.lock` rev;
  - the app's own source at the packaged version (store path, or upstream repo at that
    tag) for config keys, defaults, paths and env vars;
  - upstream issues and PRs when something looks broken, for known bugs and accepted
    fixes.
- Online, fetch single raw files at a pinned rev or tag:
  `https://raw.githubusercontent.com/<owner>/<repo>/<rev>/<path>` or
  `gh api 'repos/<owner>/<repo>/contents/<path>?ref=<rev>' -H 'Accept: application/vnd.github.raw'`.
  Locate files with `gh search code --repo <owner>/<repo> <term> --limit 10`. Never
  fetch repo trees or API listings; they overflow the context.
- When a choice rests on upstream code, name the file and rev in the reply.

## Style

- Comments: one line, saying why, not what. Use more lines only for workarounds,
  ordering or security constraints.
- Replies: short. No summaries of what the diff already shows.

## Git

- Commit only when asked. Commit straight to `main`; branch and open a PR only for a
  big refactor or when asked.
- Commit subject: `(<scope>) <Change>`, e.g. `(firefox) Offer Firefox for PDFs`.
- After pushing, report the commit and stop. Don't wait on CI.
