#!/usr/bin/env bash
set +x
set -euo pipefail
umask 077
dir=/root/.config/hookstride/coolify-backup
here=$(cd "$(dirname "$0")/.." && pwd)
[[ $(stat -c '%u:%a' "$dir/rclone.conf") == 0:600 ]]
exec 9>/run/lock/hookstride-coolify-backup.lock
flock -n 9
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
name="coolify-$(date -u +%Y%m%dT%H%M%SZ)-$(openssl rand -hex 8).tar.age"
bash "$here/coolify/export-instance.sh" "$(cat "$dir/recipient")" "$work/$name"
remote="control:$(cat "$dir/bucket")/coolify/$name"
[[ $remote =~ ^control:[a-z0-9][a-z0-9.-]{1,62}/coolify/coolify-[0-9TZ]+-[a-f0-9]+\.tar\.age$ ]]
rclone --config "$dir/rclone.conf" copyto --immutable "$work/$name" "$remote"
rclone --config "$dir/rclone.conf" copyto "$remote" "$work/download.age"
cmp -s "$work/$name" "$work/download.age"
echo "Verified offsite Coolify archive: $name"
python3 "$here/neon/heartbeat.py" "$dir/heartbeat.url"
