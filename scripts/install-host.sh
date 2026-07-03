#!/usr/bin/env bash
#
# Installs the Terraform-generated host entries and (optionally) the project CA
# onto THIS machine. Run it yourself with sudo — Terraform never touches the
# host's /etc or trust store.
#
#   sudo ./scripts/install-host.sh
#
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GEN="$ROOT/generated"
MARKER="# vms-managed"

if [[ $EUID -ne 0 ]]; then
  echo "This script modifies /etc/hosts and the CA trust store; run with sudo." >&2
  exit 1
fi

# --- /etc/hosts ---------------------------------------------------------------
if [[ -f "$GEN/hosts" ]]; then
  # Drop any previous block, then append the current one.
  sed -i "/$MARKER/,+$(( $(grep -c '' "$GEN/hosts") ))d" /etc/hosts 2>/dev/null || true
  {
    echo "$MARKER"
    grep -v '^#' "$GEN/hosts"
  } >> /etc/hosts
  echo "==> Updated /etc/hosts"
else
  echo "!! $GEN/hosts not found (run 'terraform apply' first)" >&2
fi

# --- CA trust store -----------------------------------------------------------
CA=$(find "$GEN" -maxdepth 1 -name '*-ca.crt' 2>/dev/null | head -1 || true)
if [[ -n "${CA:-}" && -f "$CA" ]]; then
  install -m 0644 "$CA" "/usr/local/share/ca-certificates/$(basename "$CA")"
  update-ca-certificates >/dev/null
  echo "==> Trusted CA: $(basename "$CA")"
else
  echo "==> No CA to install (enable_tls = false); skipping trust store"
fi

echo "Done."
