#!/usr/bin/env bash
# Called with captured successful archive-daily JSON. No private key enters Docker.
set +x
set -euo pipefail
umask 077
[[ $# == 1 ]]
dir=/root/.config/hookstride/backup
here=$(cd "$(dirname "$0")/.." && pwd)
image=$(cat "$dir/image-id")
revision=$(cat "$dir/application-revision")
[[ $image =~ ^sha256:[a-f0-9]{64}$ && $revision =~ ^[a-f0-9]{40}$ ]]
[[ $(stat -c '%u:%a' "$dir/manifest-private.pem") == 0:600 ]]
work=$(mktemp -d /var/lib/hookstride-backups/manifest.XXXXXX)
trap 'rm -rf -- "$work"' EXIT
name=$(python3 - "$1" <<'PY'
import json,re,sys
v=json.load(open(sys.argv[1]))
n=v.get("backup",v)["archive"]
if not re.fullmatch(r"[0-9]{8}T[0-9]{6}Z-[a-f0-9]{32}\.dump\.age",n):
    raise SystemExit(1)
print(n+".json")
PY
)
python3 "$here/recovery/manifest.py" sign "$1" "$revision" "$dir/manifest-private.pem" "$work/$name"
chmod 644 "$work/$name"
chown 10001:10001 "$work"
docker run --rm --network coolify --read-only --user 10001:10001 --cap-drop ALL \
  --security-opt no-new-privileges --tmpfs /tmp:rw,noexec,nosuid,size=64m \
  --env-file "$dir/storage.env" -v "$work:/manifest:ro" \
  -v "$here/recovery/storage.py:/app/storage_manifest.py:ro" "$image" \
  python /app/storage_manifest.py upload "/manifest/$name"
echo "Signed backup manifest published and verified: $name"
