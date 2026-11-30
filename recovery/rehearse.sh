#!/usr/bin/env bash
# Restore an explicitly selected verified archive into a dedicated EMPTY test DB.
set +x
set -euo pipefail
umask 077
[[ $(id -u) == 0 ]] || { echo 'Run in a private root terminal.' >&2; exit 1; }
[[ $# == 4 ]] || { echo 'Usage: rehearse.sh ARCHIVE_FILENAME SHA256 RECOVERY_HOST PRODUCTION_HOST' >&2; exit 2; }
archive=$1 expected=$2 target_host=$3 primary_host=$4
[[ $archive =~ ^[a-zA-Z0-9][a-zA-Z0-9_.-]{0,180}\.age$ && $expected =~ ^[a-f0-9]{64}$ ]]
[[ -n $target_host && -n $primary_host && $target_host != "$primary_host" ]]
mapfile -t ids < <(docker ps -q --filter label=com.docker.compose.service=database-backup)
[[ ${#ids[@]} == 1 ]] || { echo 'Expected one backup operator.' >&2; exit 1; }
cid=${ids[0]}
image=$(docker inspect "$cid" --format '{{.Image}}')
folder=$(docker exec "$cid" mktemp -d /backups/rehearsal.XXXXXX)
[[ $folder =~ ^/backups/rehearsal\.[a-zA-Z0-9]+$ ]]
docker exec "$cid" python scripts/ops/database_archive.py fetch "$folder/$archive"
printf '%s  %s\n' "$expected" "/var/lib/hookstride-backups/${folder##*/}/$archive" | sha256sum -c -
read -rsp 'Empty recovery database URL (verify-full): ' HOOKSTRIDE_TARGET_DATABASE_URL </dev/tty
echo
export HOOKSTRIDE_TARGET_DATABASE_URL
export TARGET_HOST="$target_host" PRIMARY_HOST="$primary_host"
docker exec -i -e HOOKSTRIDE_TARGET_DATABASE_URL -e TARGET_HOST -e PRIMARY_HOST "$cid" python - <<'PY'
import os
from scripts.ops import database_migration_check as c
src = c.connection_parameters("HOOKSTRIDE_SOURCE_DATABASE_URL")
dst = c.connection_parameters("HOOKSTRIDE_TARGET_DATABASE_URL")
if (src["host"] != os.environ["PRIMARY_HOST"] or src["dbname"] != "hookstride"
        or src["sslmode"] != "verify-full" or dst["host"] != os.environ["TARGET_HOST"]
        or dst["dbname"] != "hookstride_recovery" or dst["sslmode"] != "verify-full"):
    raise SystemExit("Unexpected source/target configuration.")
with c.database("HOOKSTRIDE_SOURCE_DATABASE_URL") as s, c.database("HOOKSTRIDE_TARGET_DATABASE_URL") as d:
    if s.info.server_version < 180000 or d.info.server_version < 180000:
        raise SystemExit("PostgreSQL 18 required.")
    if s.execute("SELECT inet_server_addr()").fetchone() == d.execute("SELECT inet_server_addr()").fetchone():
        raise SystemExit("Recovery address matches primary.")
    c.ensure_source(s)
    c.ensure_empty_target(d)
print("Isolated empty target verified.")
PY
docker run --rm --network coolify --user 10001:10001 --read-only --cap-drop ALL \
  --security-opt no-new-privileges \
  --tmpfs /tmp:rw,noexec,nosuid,mode=0700,uid=10001,gid=10001,size=64m \
  --tmpfs /run/recovery:rw,noexec,nosuid,mode=0700,uid=10001,gid=10001,size=512m \
  -v /data/coolify/ssl/coolify-ca.crt:/run/hookstride-db/ca.crt:ro \
  -v /root/.config/hookstride/recovery/backup.agekey:/run/keys/backup.agekey:ro \
  -v "/var/lib/hookstride-backups/${folder##*/}:/archives:ro" \
  -e HOOKSTRIDE_TARGET_DATABASE_URL -e HOOKSTRIDE_BACKUP_AGE_IDENTITY_FILE=/run/keys/backup.agekey \
  "$image" python scripts/ops/database_archive.py restore "/archives/$archive"
unset HOOKSTRIDE_TARGET_DATABASE_URL
echo 'Restore completed. Verify counts, constraints, sequences and signing-key decryption before accepting recovery.'
