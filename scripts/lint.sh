#!/usr/bin/env nix-shell
# shellcheck shell=bash
#!nix-shell --quiet -i bash -p actionlint coreutils git nixfmt shellcheck shfmt

# Checks the format of Nix and shell files, and lints shell scripts and GitHub workflows

set -euo pipefail

REPO_DIR="$(dirname "$(dirname "$(realpath "${BASH_SOURCE[0]}")")")"
cd "$REPO_DIR"

mapfile -t nix_files < <(git ls-files '*.nix')
mapfile -t shell_files < <(git ls-files '*.sh')

failed=0
nixfmt --check "${nix_files[@]}" || failed=1
shfmt -i 2 -ci -bn -d "${shell_files[@]}" || failed=1
shellcheck "${shell_files[@]}" || failed=1
actionlint || failed=1

if ((failed)); then
  echo "[❌] Lint failed" >&2
  exit 1
fi
echo "[✔️] No problems found"
