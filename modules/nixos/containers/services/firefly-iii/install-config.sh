# Installs a Data Importer config downloaded after an Enable Banking import, e.g. to
# renew the bank authorization. Replaces the config for the same Firefly III accounts.
# Usage: firefly-iii-install-config CONFIG.json

if [[ $# -ne 1 || ! -f $1 ]]; then
  echo "Usage: firefly-iii-install-config CONFIG.json" >&2
  exit 2
fi
if [[ $EUID -ne 0 ]]; then
  exec sudo "$0" "$(realpath "$1")"
fi
config="$1"

fail() {
  echo "Error: $*" >&2
  exit 1
}

jq -e . "$config" >/dev/null 2>&1 || fail "$config is not valid JSON"
[[ "$(jq -r .flow "$config")" == eb ]] \
  || fail "not an Enable Banking config (flow: $(jq -r .flow "$config"))"
jq -e '.enable_banking_sessions | length > 0' "$config" >/dev/null \
  || fail "no Enable Banking session: run the import through the bank login first"
# 0 is "create a new account": it would duplicate the existing one daily
jq -e '.accounts | length > 0 and all(.[]; . > 0)' "$config" >/dev/null \
  || fail "map every bank account to an existing Firefly III account, not a new one"

# Firefly III account IDs: identify which installed config this one replaces
accounts="$(jq -c '[.accounts[]] | sort' "$config")"
target=""
for existing in "$IMPORT_DIR"/*.json; do
  [[ -e $existing ]] || continue
  if [[ "$(jq -c '[.accounts[]?] | sort' "$existing" 2>/dev/null)" == "$accounts" ]]; then
    target="$existing"
    break
  fi
done
target="${target:-$IMPORT_DIR/account-$(jq -r 'join("-")' <<<"$accounts").json}"

# Daily runs only need recent days: the whole history costs bank requests, which
# PSD2 limits to ~4 a day without the user present
tmp="$(mktemp "$IMPORT_DIR/.install.XXXXXX")"
trap 'rm -f "$tmp"' EXIT
jq 'if .date_range == "all" then .date_range = "partial" else . end
  | if .date_range == "partial" and (.date_range_number // 0) <= 0
    then .date_range_number = 30 | .date_range_unit = "d" else . end' \
  "$config" >"$tmp"
chown --reference="$IMPORT_DIR" "$tmp"
chmod 0660 "$tmp"

if [[ -e $target ]]; then
  cp -a "$target" "$target.prev"
  echo "Replacing $target (previous one kept as $target.prev)"
else
  echo "Installing new config $target"
fi
mv "$tmp" "$target"
trap - EXIT

jq -r '"  bank:       \(.enable_banking_bank // "?") (\(.enable_banking_country // "?"))",
  "  accounts:   \([.accounts[]] | map(tostring) | join(", ")) (Firefly III IDs)",
  "  date range: \(if .date_range == "partial"
    then "last \(.date_range_number) \(.date_range_unit)" else .date_range end)",
  "  rules:      \(.rules)"' "$target"
echo "The next scheduled run uses it; avoid manual runs today (bank request limit)."
