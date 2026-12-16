#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
file=app/libs/rclone.aar
digest=e90eb46b2df04e82779f10d67038a6be89416306a50e96e7e2705694f680a254
verify() { echo "$digest  $1" | shasum -a 256 -c -; }
if [[ -f "$file" ]] && verify "$file"; then exit 0; fi
mkdir -p app/libs
tmp="$(mktemp -d)"
trap 'rm -f "$tmp/rclone.aar"; rmdir "$tmp"' EXIT
gh release download engine-v1.75.2 --repo e-onux/syncdeck -p rclone.aar --dir "$tmp"
verify "$tmp/rclone.aar"
mv "$tmp/rclone.aar" "$file"
