#!/usr/bin/env nix-shell
# shellcheck shell=bash
#!nix-shell --quiet -i bash -p coreutils gnugrep gnused findutils

set -euo pipefail

REPO_DIR="$(dirname "$(dirname "$(realpath "${BASH_SOURCE[0]}")")")"
FLAKE="$REPO_DIR/modules/flake/meta.nix"

current="$(grep -oP 'stateVersion = "\K[^"]*' "$FLAKE")" || {
  echo "[❌] No stateVersion line found in $FLAKE" >&2
  exit 1
}
release="$(nix eval --raw --inputs-from "$REPO_DIR" nixpkgs#lib.trivial.release)"
echo "Locked nixpkgs release: $release (stateVersion: $current)"

if [[ ! "$release" =~ ^[0-9]+\.[0-9]+$ ]]; then
  echo "[❌] Unexpected nixpkgs release: '$release'" >&2
  exit 1
fi

# Only forward: a lower value would re-enable older stateful defaults
if [[ "$(printf '%s\n' "$release" "$current" | sort -V | tail -1)" == "$current" ]]; then
  echo "[✔️] stateVersion already on $current"
  exit 0
fi

sed -i "s|stateVersion = \"[^\"]*\";|stateVersion = \"$release\";|" "$FLAKE"
echo "[✔️] stateVersion raised to $release (was $current)"

# Modules whose defaults depend on the new value, for the PR's reviewer
nixpkgs="$(nix eval --raw --inputs-from "$REPO_DIR" nixpkgs#path)"
mapfile -t gated < <(
  grep -rlE "stateVersion[^;]*\"${release//./\\.}\"" "$nixpkgs/nixos/modules" | sed "s|^$nixpkgs/||" | sort
)
if ((${#gated[@]})); then
  echo "Modules with defaults gated on $release:"
  # shellcheck disable=SC2016 # Markdown code spans
  printf -- '- `%s`\n' "${gated[@]}"
else
  echo "No NixOS module defaults are gated on $release"
fi
