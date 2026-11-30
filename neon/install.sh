#!/usr/bin/env bash
# Replacement host only. Existing live configuration is never overwritten.
set +x
set -euo pipefail
umask 077
[[ $(id -u) == 0 && $# == 2 && $2 == --prepare-only && $1 =~ ^sha256:[a-f0-9]{64}$ ]]
dir=/root/.config/hookstride/neon-sync
here=$(cd "$(dirname "$0")" && pwd)
[[ ! -e "$dir" && ! -e /etc/systemd/system/hookstride-neon-sync.service && ! -e /etc/systemd/system/hookstride-neon-sync.timer ]] || {
  echo 'Existing synchronization configuration; refusing overwrite.' >&2; exit 1;
}
docker image inspect "$1" >/dev/null
tmp=$(mktemp -d)
cid=
trap '[[ -z "$cid" ]] || docker rm -v "$cid" >/dev/null; rm -rf -- "$tmp"' EXIT
cid=$(docker create --network none "$1")
docker cp "$cid:/app/scripts/ops/database_sync.py" "$tmp/upstream.py"
python3 "$here/patch_operator.py" "$tmp/upstream.py" "$tmp/database_sync.py"
install -d -m 700 "$dir"
install -m 644 "$tmp/database_sync.py" "$dir/database_sync.py"
install -m 700 "$here/run-sync.sh" "$dir/run-sync.sh"
install -m 600 "$here/heartbeat.py" "$dir/heartbeat.py"
install -m 600 "$here/operator.env.example" "$dir/operator.env"
printf '%s\n' "$1" > "$dir/image-id"
install -m 644 "$here/hookstride-neon-sync.service" /etc/systemd/system/
install -m 644 "$here/hookstride-neon-sync.timer" /etc/systemd/system/
systemctl daemon-reload
echo 'Prepared only. Configure private URLs, endpoint pins and heartbeat. Run check and rehearse before authorizing apply and enabling timer.'
