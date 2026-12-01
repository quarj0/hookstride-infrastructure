#!/usr/bin/env bash
# Restore an encrypted R2 archive without contacting the old primary.
set +x
set -euo pipefail
umask 077
[[ $(id -u) == 0 && $# == 7 ]] || {
  echo 'Usage: restore-offsite.sh IMAGE_ID STORAGE_ENV AGE_IDENTITY ARCHIVE SHA256 TARGET_HOST TARGET_DB' >&2; exit 2;
}
image=$1 storage=$2 identity=$3 archive=$4 expected=$5 host=$6 db=$7
[[ $image =~ ^sha256:[a-f0-9]{64}$ && $archive =~ ^[0-9]{8}T[0-9]{6}Z-[a-f0-9]{32}\.dump\.age$ && $expected =~ ^[a-f0-9]{64}$ ]]
[[ $host =~ ^[a-zA-Z0-9][a-zA-Z0-9.-]*$ && ( $db == hookstride || $db == hookstride_recovery ) ]]
[[ -f $storage && -f $identity && ! -L $storage && ! -L $identity ]]
[[ $(stat -c '%u:%a' "$storage") == 0:600 ]]
# Never pass source DB credentials, signing keys or age identity to fetch.
allowed='^HOOKSTRIDE_BACKUP_S3_(PROVIDER|ENDPOINT|REGION|BUCKET|ACCESS_KEY_ID|SECRET_ACCESS_KEY)='
if grep -Ev "$allowed|^#|^$" "$storage" >/dev/null; then
  echo 'Storage environment contains unexpected fields.' >&2; exit 1
fi
docker image inspect "$image" >/dev/null
docker network inspect coolify >/dev/null
base=/var/lib/hookstride-backups
install -d -m 700 -o 10001 -g 10001 "$base"
work=$(mktemp -d "$base/offsite.XXXXXX")
keydir=$(mktemp -d /dev/shm/hookstride-key.XXXXXX)
trap 'rm -rf -- "$work" "$keydir"' EXIT
chown 10001:10001 "$work" "$keydir"
chmod 700 "$work" "$keydir"
install -o 10001 -g 10001 -m 400 "$identity" "$keydir/identity.agekey"
common=(--rm --network coolify --user 10001:10001 --read-only --cap-drop ALL --security-opt no-new-privileges --tmpfs /tmp:rw,noexec,nosuid,mode=0700,uid=10001,gid=10001,size=64m)
docker run "${common[@]}" --env-file "$storage" -v "$work:/archives" "$image" \
  python scripts/ops/database_archive.py fetch "/archives/$archive"
printf '%s  %s\n' "$expected" "$work/$archive" | sha256sum -c -
read -rsp 'Target direct URL with verify-full: ' HOOKSTRIDE_TARGET_DATABASE_URL </dev/tty
echo
read -rp "Type RESTORE $host/$db to approve the isolated empty target: " confirmation </dev/tty
[[ $confirmation == "RESTORE $host/$db" ]]
export HOOKSTRIDE_TARGET_DATABASE_URL
export EXPECTED_HOST="$host" EXPECTED_DB="$db"
ca=()
if [[ -f /data/coolify/ssl/coolify-ca.crt ]]; then
  ca=(-v /data/coolify/ssl/coolify-ca.crt:/run/hookstride-db/ca.crt:ro)
fi
docker run -i "${common[@]}" "${ca[@]}" -e HOOKSTRIDE_TARGET_DATABASE_URL -e EXPECTED_HOST -e EXPECTED_DB "$image" python - <<'PY'
import os
from scripts.ops import database_migration_check as c
p=c.connection_parameters("HOOKSTRIDE_TARGET_DATABASE_URL")
if (p["host"] != os.environ["EXPECTED_HOST"] or p["dbname"] != os.environ["EXPECTED_DB"]
    or p["sslmode"] != "verify-full" or "-pooler" in p["host"]):
    raise SystemExit("Unexpected recovery endpoint.")
with c.database("HOOKSTRIDE_TARGET_DATABASE_URL") as db:
    if db.info.server_version // 10000 != 18:
        raise SystemExit("Expected PostgreSQL 18.")
    c.ensure_empty_target(db)
print("Empty verified TLS target.")
PY
docker run "${common[@]}" "${ca[@]}" \
  --tmpfs /run/recovery:rw,noexec,nosuid,mode=0700,uid=10001,gid=10001,size=512m \
  -v "$keydir/identity.agekey:/run/keys/identity.agekey:ro" -v "$work:/archives:ro" \
  -e HOOKSTRIDE_TARGET_DATABASE_URL -e HOOKSTRIDE_BACKUP_AGE_IDENTITY_FILE=/run/keys/identity.agekey \
  "$image" python scripts/ops/database_archive.py restore "/archives/$archive"
echo 'Restore completed; target is not approved for service. Before starting writers, verify grants and fencing and complete the account erasure recovery gate in docs/account-erasure.md if erasure has ever been enabled.'
