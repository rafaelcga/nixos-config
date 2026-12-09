#!/usr/bin/env nix-shell
# shellcheck shell=bash
#!nix-shell --quiet -i bash -p coreutils gnugrep gnused go

set -euo pipefail

ROOT_DIR="$(dirname "$(realpath "${BASH_SOURCE[0]}")")"
REPO_DIR="$(dirname "$(dirname "$ROOT_DIR")")"
PKG_FILE="$ROOT_DIR/package.nix"

echo "Checking for Caddy plugin updates..."

grep -oP '"\Kgithub\.com/[^"@]+@[^"]+' "$PKG_FILE" | while read -r plugin; do
  printf " %s " "$plugin"

  plugin_path="${plugin%@*}"
  old_version="${plugin#*@}"
  # The Go module is github.com/<owner>/<repo>; plugins may be subpackages of it
  module="$(cut -d/ -f1-3 <<<"$plugin_path")"

  if ! new_version="$(go list -m -f '{{.Version}}' "$module@latest" 2>/dev/null)" || [[ -z "$new_version" ]]; then
    echo "[❌] error: could not find the latest version"
    continue
  fi

  if [[ "$old_version" != "$new_version" ]]; then
    sed -i "s|\"$plugin\"|\"$plugin_path@$new_version\"|" "$PKG_FILE"
    echo "[✔️] updated: $old_version -> $new_version"
  else
    echo "[✔️] up-to-date"
  fi
done

# The vendored modules are a fixed-output derivation: with an unchanged hash, Nix
# could reuse a stale build. Fake it to force a rebuild, then compare the real ones
printf "Checking the derivation hash... "
old_hash="$(grep -oP 'hash = "\K[^"]+' "$PKG_FILE")"
sed -i -E 's|hash = "[^"]*"|hash = "sha256-AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA="|' "$PKG_FILE"
if ! output="$("$REPO_DIR/scripts/update_hash.sh" -p "$PKG_FILE" 2>&1)"; then
  sed -i "s|hash = \"[^\"]*\"|hash = \"$old_hash\"|" "$PKG_FILE"
  echo "[❌] error"
  echo "$output"
  exit 1
fi
new_hash="$(grep -oP 'hash = "\K[^"]+' "$PKG_FILE")"

if [[ "$old_hash" != "$new_hash" ]]; then
  echo "[✔️] updated: $old_hash -> $new_hash"
else
  echo "[✔️] up-to-date"
fi
