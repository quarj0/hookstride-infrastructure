#!/usr/bin/env bash
# Fresh Ubuntu host only; use an independently reviewed installer and checksum.
set -euo pipefail
umask 077
[[ $(id -u) == 0 && $# == 3 && $3 == --install-on-new-host ]] || {
  echo 'Usage (root): install-coolify.sh REVIEWED_INSTALLER SHA256 --install-on-new-host' >&2; exit 2;
}
. /etc/os-release
[[ $ID == ubuntu && $VERSION_ID == 24.04 ]]
[[ $2 =~ ^[a-f0-9]{64}$ && -f $1 ]]
[[ ! -e /data/coolify && ! -e /etc/systemd/system/hookstride-neon-sync.service ]] || {
  echo 'Existing infrastructure detected; refusing installation.' >&2; exit 1;
}
if command -v docker >/dev/null; then
  inventory=$(docker ps -aq) || {
    echo 'Cannot read Docker inventory; refusing installation.' >&2; exit 1;
  }
  if [[ -n $inventory ]]; then
    echo 'Existing Docker containers detected; refusing installation.' >&2; exit 1
  fi
fi
tmp=$(mktemp)
trap 'rm -f -- "$tmp"' EXIT
cp -- "$1" "$tmp"
printf '%s  %s\n' "$2" "$tmp" | sha256sum -c -
bash "$tmp"
docker info >/dev/null
docker network inspect coolify >/dev/null
echo 'Coolify installation completed; configure access and restore its settings before deploying applications.'
