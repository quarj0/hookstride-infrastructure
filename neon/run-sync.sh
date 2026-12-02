#!/usr/bin/env bash
set +x
set -euo pipefail
umask 077
DIR=/root/.config/hookstride/neon-sync
mode=${1:-check}
[[ $mode == check || $mode == rehearse || $mode == apply ]]
[[ ! -e "$DIR/PROMOTED" ]] || { echo 'Neon promoted/fenced; sync blocked.' >&2; exit 1; }
image=$(cat "$DIR/image-id")
[[ $image =~ ^sha256:[a-f0-9]{64}$ ]]
exec 9>/run/lock/hookstride-neon-sync.lock
flock -n 9
if ! docker image inspect "$image" >/dev/null 2>&1; then
  /bin/bash /opt/hookstride-infrastructure/bootstrap/operator-image.sh ensure "$image"
fi
[[ ! -e "$DIR/PROMOTED" ]]
docker run --rm --name hookstride-neon-sync-job --network coolify \
  --user 10001:10001 --read-only --cap-drop ALL --security-opt no-new-privileges \
  --tmpfs /tmp:rw,noexec,nosuid,mode=0700,uid=10001,gid=10001,size=64m \
  --env-file "$DIR/operator.env" \
  -v /data/coolify/ssl/coolify-ca.crt:/run/hookstride-db/ca.crt:ro \
  -v "$DIR/database_sync.py:/app/scripts/ops/database_sync.py:ro" \
  "$image" python -B scripts/ops/database_sync.py "$mode"
if [[ $mode == apply ]]; then
  python3 "$DIR/heartbeat.py" "$DIR/heartbeat.url"
fi
