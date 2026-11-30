#!/usr/bin/env bash
# Opt-in alternative to Coolify scheduled backups; do not run both.
set -euo pipefail
umask 077
[[ $(id -u) == 0 && $# == 2 && $2 == --prepare-only && $1 =~ ^sha256:[a-f0-9]{64}$ ]]
dir=/root/.config/hookstride/backup
here=$(cd "$(dirname "$0")" && pwd)
[[ $here == /opt/hookstride-infrastructure/backup ]]
[[ ! -e "$dir" && ! -e /etc/systemd/system/hookstride-portable-backup.service && ! -e /etc/systemd/system/hookstride-portable-backup.timer ]]
inventory=$(docker ps -q --filter label=com.docker.compose.service=database-backup) || { echo "Cannot read Docker inventory." >&2; exit 1; }
[[ -z $inventory ]]
docker image inspect "$1" >/dev/null
install -d -m 700 "$dir"
install -d -o 10001 -g 10001 -m 700 /var/lib/hookstride-backups
install -m 700 "$here/run.sh" "$dir/run.sh"
install -m 644 "$here/check-source.py" "$dir/check-source.py"
install -m 600 "$here/operator.env.example" "$dir/operator.env"
printf '%s\n' "$1" > "$dir/image-id"
install -m 644 "$here/hookstride-portable-backup.service" /etc/systemd/system/
install -m 644 "$here/hookstride-portable-backup.timer" /etc/systemd/system/
systemctl daemon-reload
echo 'Prepared only. Set private environment, signed manifest key, application revision, storage.env and heartbeat.url per docs/recovery-automation.md. Verify backup before enabling timer.'
