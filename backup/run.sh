#!/usr/bin/env bash
set +x
set -euo pipefail
umask 077
dir=/root/.config/hookstride/backup
image=$(cat "$dir/image-id")
[[ $image =~ ^sha256:[a-f0-9]{64}$ ]]
exec 9>/run/lock/hookstride-portable-backup.lock
flock -n 9
if ! docker image inspect "$image" >/dev/null 2>&1; then
  /bin/bash /opt/hookstride-infrastructure/bootstrap/operator-image.sh ensure "$image"
fi
# Prevent simultaneous use with the Coolify backup resource on this host.
inventory=$(docker ps -q --filter label=com.docker.compose.service=database-backup) || { echo "Cannot read Docker inventory." >&2; exit 1; }
[[ -z $inventory ]] || {
  echo 'Coolify backup resource is running; use its scheduler instead.' >&2; exit 1;
}
result=$(mktemp)
trap 'rm -f -- "$result"' EXIT
test -s "$dir/manifest-private.pem"
test -s "$dir/application-revision"
test -s "$dir/storage.env"
test -s "$dir/heartbeat.url"
docker run --rm --name hookstride-portable-backup --network coolify \
  --user 10001:10001 --read-only --cap-drop ALL --security-opt no-new-privileges \
  --tmpfs /tmp:rw,noexec,nosuid,mode=0700,uid=10001,gid=10001,size=64m \
  --env-file "$dir/operator.env" -e HOOKSTRIDE_BACKUP_HEARTBEAT_URL= \
  -v /data/coolify/ssl/coolify-ca.crt:/run/hookstride-db/ca.crt:ro \
  -v /var/lib/hookstride-backups:/backups \
  -v "$dir/check-source.py:/app/check-source.py:ro" \
  "$image" sh -ec 'python /app/check-source.py >&2 && exec python scripts/ops/database_sync.py archive-daily' > "$result"
/opt/hookstride-infrastructure/backup/sign-and-publish.sh "$result"
cat "$result"
python3 /opt/hookstride-infrastructure/neon/heartbeat.py "$dir/heartbeat.url"
