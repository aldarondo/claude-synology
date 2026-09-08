#!/usr/bin/env bash
# Install or update the NordVPN watchdog on the Synology NAS.
#
# Run from the claude-synology repo root:
#     bash scripts/install-vpn-watchdog.sh
#
# The script is base64-encoded for the trip so quoting, tabs and UTF-8 in the
# comments survive the SSH round-trip intact — the same technique the coordinator
# deploy workflow uses for .env files.

set -euo pipefail

# Git Bash / MSYS rewrites any argument that looks like a Unix absolute path
# into a Windows one, so /usr/local/bin/... arrives as C:/Program Files/Git/usr/...
# Every remote path below is a NAS path and must be passed through untouched.
export MSYS_NO_PATHCONV=1

cd "$(dirname "$0")/.."

SRC="scripts/vpn-watchdog.sh"
DEST="/usr/local/bin/vpn-watchdog.sh"
CRON_LINE="*/10\t*\t*\t*\t*\troot\t$DEST"

[ -f "$SRC" ] || { echo "missing $SRC" >&2; exit 1; }

# Fail early on CRLF: DSM's /bin/sh will not run a script with \r line endings.
if grep -q $'\r' "$SRC"; then
    echo "ERROR: $SRC has CRLF line endings; convert to LF before installing." >&2
    exit 1
fi

sh -n "$SRC" || { echo "ERROR: $SRC failed syntax check" >&2; exit 1; }

echo "Uploading $SRC -> $DEST ..."
# `file upload` pipes content over stdin, so it is not limited by the SSH
# command line — a base64 one-liner of this script silently exceeded that and
# left the old version in place while reporting nothing.
python skills/synology.py file upload "$SRC" "$DEST" --mode 755

echo
echo "Verifying it parses on the NAS ..."
python skills/synology.py ssh "sh -n '$DEST' && echo 'sh -n OK'" --sudo

echo
echo "Ensuring crontab entry (fields must be real tabs) ..."
python skills/synology.py ssh \
    "grep -q 'vpn-watchdog' /etc/crontab || printf '$CRON_LINE\n' >> /etc/crontab; grep -n 'vpn-watchdog' /etc/crontab | cat -A" \
    --sudo --yes

echo
echo "Reloading crond ..."
python skills/synology.py ssh "/usr/syno/bin/synosystemctl restart crond && echo crond reloaded" --sudo --yes

echo
echo "Done. Watch it with:"
echo "  python skills/synology.py ssh 'tail -20 /var/log/vpn-watchdog.log' --sudo"
