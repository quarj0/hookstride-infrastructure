#!/usr/bin/env bash
# Control-plane backup only, encrypted before leaving private tmpfs.
set +x
set -euo pipefail
umask 077
[[ $(id -u) == 0 && $# == 2 && $1 == age1* && $2 == *.age ]]
out=$(realpath -m "$2")
[[ ! -e $out && ! -L $out ]]
work=$(mktemp -d /dev/shm/hookstride-coolify.XXXXXX)
tmp=$(mktemp "$(dirname "$out")/.coolify.XXXXXX")
trap 'rm -rf -- "$work"; rm -f -- "$tmp"' EXIT
docker inspect coolify coolify-db >/dev/null
docker inspect coolify --format '{{.Image}}' > "$work/coolify-image-id"
docker inspect coolify --format '{{.Config.Image}}' > "$work/coolify-image-ref"
docker inspect coolify-db --format '{{.Image}}' > "$work/database-image-id"
# PostgreSQL's dump is transactionally consistent; never include app volumes.
docker exec coolify-db pg_dump -U coolify -d coolify -Fc --no-owner --no-acl > "$work/coolify.dmp"
test -s "$work/coolify.dmp"
docker exec -i coolify-db pg_restore --list < "$work/coolify.dmp" >/dev/null
python3 - "$work/app-key" <<'PY'
from pathlib import Path
import sys
lines=[x for x in Path("/data/coolify/source/.env").read_text().splitlines() if x.startswith("APP_KEY=")]
if len(lines)!=1 or not lines[0].startswith("APP_KEY=base64:"):
    raise SystemExit("Missing or unsupported Coolify APP_KEY.")
Path(sys.argv[1]).write_text(lines[0]+"\n")
PY
mkdir -m 700 "$work/ssh-keys"
bad=$(find /data/coolify/ssh/keys -mindepth 1 ! -type f ! -type d -print -quit)
[[ -z $bad ]]
cp -a /data/coolify/ssh/keys/. "$work/ssh-keys/"
# Authorized keys are reference material; never overwrite a replacement host's access.
if [[ -f /root/.ssh/authorized_keys ]]; then
  cp /root/.ssh/authorized_keys "$work/authorized_keys.reference"
fi
find "$work" -type d -exec chmod 700 {} +
find "$work" -type f -exec chmod 600 {} +
tar -C "$work" -cf - . | age -r "$1" > "$tmp"
ln "$tmp" "$out"
sha256sum "$out"
