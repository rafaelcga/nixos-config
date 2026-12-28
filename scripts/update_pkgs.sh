#!/usr/bin/env nix-shell
# shellcheck shell=bash
#!nix-shell --quiet -i bash -p coreutils gnugrep nix-update

set -euo pipefail

REPO_DIR="$(dirname "$(dirname "$(realpath "${BASH_SOURCE[0]}")")")"
cd "$REPO_DIR"

# Packages with an update.sh use it; the rest use nix-update
function update_pkg() {
  local pkg="$1"

  if [[ -f "pkgs/$pkg/update.sh" ]]; then
    # Its own lines, indented below the package's
    echo
    (cd "pkgs/$pkg" && ./update.sh)
    return
  fi

  # Overrides that reuse nixpkgs' `src` have nothing of their own to update
  if ! grep -q 'src = ' "pkgs/$pkg/package.nix"; then
    echo "[↷] skipped: source tracked by nixpkgs"
    return
  fi

  # Unstable (commit-pinned) packages track the default branch, not releases
  local args=(--flake)
  if grep -q 'version = ".*-unstable-' "pkgs/$pkg/package.nix"; then
    args+=(--version=branch)
  fi
  # nix-update only finds the dependency hashes of builders it knows
  if grep -q 'bunDeps = ' "pkgs/$pkg/package.nix"; then
    args+=(--custom-dep=bunDeps)
  fi
  # Release assets tagged v<version>: ignore pre-releases and other tags
  if grep -q 'releases/download/v' "pkgs/$pkg/package.nix"; then
    args+=(--version-regex '^v([0-9.-]+)$')
  fi

  local output change
  if ! output="$(nix-update "$pkg" "${args[@]}" 2>&1)"; then
    echo "  ${output//$'\n'/$'\n'  }"
    return 1
  fi

  change="$(grep -oP 'Update \K\S+ -> \S+' <<<"$output" || true)"
  if [[ -n "$change" ]]; then
    echo "[✔️] updated: $change"
  else
    echo "[✔️] up-to-date"
  fi
}

echo "Upgrading local packages..."

backup="$(mktemp -d)"
trap 'rm -rf "$backup"' EXIT

failed=0
for pkg_file in pkgs/*/package.nix; do
  pkg="$(basename "$(dirname "$pkg_file")")"
  printf "❖ %s " "$pkg"
  cp -a "pkgs/$pkg" "$backup/"
  if ! update_pkg "$pkg"; then
    # A new version with the old hashes wouldn't build
    cp -a "$backup/$pkg/." "pkgs/$pkg/"
    echo "  [❌] $pkg update failed"
    failed=1
  fi
done

if ((failed)); then
  echo "❌ One or more package updates failed."
  exit 1
fi
