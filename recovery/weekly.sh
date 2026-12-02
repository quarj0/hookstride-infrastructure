#!/usr/bin/env bash
# Run on a dedicated recovery host, never on the production server.
set +x
set -euo pipefail
umask 077
[[ $(id -u) == 0 ]]
dir=/root/.config/hookstride/weekly
here=$(cd "$(dirname "$0")/.." && pwd)
[[ -f "$dir/DEDICATED_RECOVERY_HOST" ]]
for secret in storage.env signing.env backup.agekey heartbeat.url; do
  [[ $(stat -c '%u:%a' "$dir/$secret") == 0:600 ]]
done
if grep -Ev '^(HOOKSTRIDE_BACKUP_S3_(PROVIDER|ENDPOINT|REGION|BUCKET|ACCESS_KEY_ID|SECRET_ACCESS_KEY)=|#|$)' "$dir/storage.env" >/dev/null; then exit 1; fi
if grep -Ev '^(WEBHOOK_SIGNING_(KEYS|ACTIVE_KEY_ID)=|#|$)' "$dir/signing.env" >/dev/null; then exit 1; fi
[[ ! -e /data/coolify && ! -e /root/.config/hookstride/neon-sync ]]
exec 9>/run/lock/hookstride-weekly-recovery.lock
flock -n 9
inventory=$(docker ps -aq)
[[ -z $inventory ]] || { echo 'Recovery host already has containers; aborting.' >&2; exit 1; }
image=$(cat "$dir/image-id")
pg=$(cat "$dir/postgres-image")
[[ $image =~ ^sha256:[a-f0-9]{64}$ && $pg =~ ^postgres@sha256:[a-f0-9]{64}$ ]]
if ! docker image inspect "$image" >/dev/null 2>&1; then
  /bin/bash /opt/hookstride-infrastructure/bootstrap/operator-image.sh ensure "$image"
fi
docker image inspect "$image" "$pg" >/dev/null
work=$(mktemp -d /dev/shm/hookstride-weekly.XXXXXX)
download=$(mktemp -d /var/tmp/hookstride-archive.XXXXXX)
suffix=$(openssl rand -hex 8)
network="hookstride-dr-$suffix"
db="hookstride-dr-db-$suffix"
restore="hookstride-dr-restore-$suffix"
fetch="hookstride-dr-fetch-$suffix"
cleanup() {
    docker rm -fv "$restore" "$fetch" "$db" >/dev/null 2>&1 || true
    docker network rm "$network" >/dev/null 2>&1 || true
    rm -rf -- "$work" "$download"
}
trap cleanup EXIT
trap 'exit 130' INT TERM
start=$(date +%s)
chown 10001:10001 "$download"
common=(--rm --user 10001:10001 --read-only --cap-drop ALL --security-opt no-new-privileges --tmpfs /tmp:rw,noexec,nosuid,size=64m)
fetch_run() {
  docker run "${common[@]}" --name "$fetch" --network bridge --env-file "$dir/storage.env" \
    -v "$download:/archives" -v "$here/recovery/storage.py:/app/storage_manifest.py:ro" "$image" "$@"
}
name=$(fetch_run python /app/storage_manifest.py latest unused)
[[ $name =~ ^[0-9]{8}T[0-9]{6}Z-[a-f0-9]{32}\.dump\.age\.json$ ]]
fetch_run python /app/storage_manifest.py fetch "/archives/$name"
python3 "$here/recovery/manifest.py" verify "$download/$name" "$dir/manifest-public.pem" --max-age-hours 48 > "$work/verified.json"
archive=$(python3 -c 'import json,sys;print(json.load(open(sys.argv[1]))["archive"])' "$work/verified.json")
[[ $name == "$archive.json" ]]
revision=$(python3 -c 'import json,sys;print(json.load(open(sys.argv[1]))["application_revision"])' "$work/verified.json")
[[ $revision == "$(cat "$dir/application-revision")" ]]
fetch_run python scripts/ops/database_archive.py fetch "/archives/$archive"
python3 "$here/recovery/manifest.py" verify "$download/$name" "$dir/manifest-public.pem" --max-age-hours 48 --archive "$download/$archive" >/dev/null
# No storage credentials or source URL are passed to the restore network.
docker network create --internal "$network" >/dev/null
mkdir -m 700 "$work/cert" "$work/keys"
openssl req -x509 -newkey rsa:2048 -nodes -days 2 -subj "/CN=$db" \
  -addext "subjectAltName=DNS:$db" -keyout "$work/cert/server.key" -out "$work/cert/server.crt" 2>/dev/null
chmod 644 "$work/cert/server.crt"
chmod 600 "$work/cert/server.key"
chmod 755 "$work/cert"
install -o 10001 -g 10001 -m 400 "$dir/backup.agekey" "$work/keys/backup.agekey"
chown 10001:10001 "$work/keys"
POSTGRES_PASSWORD=$(openssl rand -hex 32)
export POSTGRES_PASSWORD
docker run -d --name "$db" --network "$network" --network-alias "$db" \
  -e POSTGRES_PASSWORD -e POSTGRES_DB=hookstride_recovery \
  --tmpfs /var/lib/postgresql:rw,nosuid,size=2g \
  --tmpfs /run/dr-cert:rw,nosuid,size=8m \
  -v "$work/cert:/cert:ro" --entrypoint /bin/sh "$pg" -ec \
  'cp /cert/server.* /run/dr-cert/; chown postgres:postgres /run/dr-cert/server.*; chmod 600 /run/dr-cert/server.key; exec docker-entrypoint.sh postgres -c ssl=on -c ssl_cert_file=/run/dr-cert/server.crt -c ssl_key_file=/run/dr-cert/server.key' >/dev/null
export HOOKSTRIDE_TARGET_DATABASE_URL="postgresql://postgres:$POSTGRES_PASSWORD@$db/hookstride_recovery?sslmode=verify-full&sslrootcert=/run/ca.crt"
unset POSTGRES_PASSWORD
ready=0
for _ in $(seq 1 90); do
  if docker exec "$db" pg_isready -h 127.0.0.1 -U postgres -d hookstride_recovery >/dev/null 2>&1; then ready=1; break; fi
  sleep 1
done
[[ $ready == 1 ]]
isolated=("${common[@]}" --name "$restore" --network "$network" -e HOOKSTRIDE_TARGET_DATABASE_URL -v "$work/cert/server.crt:/run/ca.crt:ro")
docker run "${isolated[@]}" --tmpfs /run/recovery:rw,noexec,nosuid,mode=0700,uid=10001,gid=10001,size=512m \
  -v "$work/keys/backup.agekey:/run/keys/backup.agekey:ro" -v "$download:/archives:ro" \
  -e HOOKSTRIDE_BACKUP_AGE_IDENTITY_FILE=/run/keys/backup.agekey "$image" \
  python scripts/ops/database_archive.py restore "/archives/$archive"
# Signing keys available only to the isolated read-only verifier.
docker run "${isolated[@]}" --env-file "$dir/signing.env" \
  -v "$here/recovery/verify.py:/app/recovery_verify.py:ro" "$image" python /app/recovery_verify.py
echo "Weekly isolated recovery passed; elapsed seconds: $(($(date +%s)-start))"
python3 "$here/neon/heartbeat.py" "$dir/heartbeat.url"
