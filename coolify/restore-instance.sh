#!/usr/bin/env bash
# Replacement host only. Leaves Coolify stopped so restored jobs cannot run.
set +x
set -euo pipefail
umask 077
[[ $(id -u) == 0 && $# == 3 && $3 == --replace-new-instance ]]
[[ -f /root/.config/hookstride/REPLACEMENT_HOST && ! -e /root/.config/hookstride/neon-sync ]]
here=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d /dev/shm/hookstride-coolify-restore.XXXXXX)
trap 'rm -rf -- "$work"' EXIT
bash "$here/secrets/open.sh" "$1" "$2" "$work/bundle"
b=$work/bundle
for f in coolify-image-id coolify-image-ref database-image-id coolify.dmp app-key; do
  [[ -s "$b/$f" ]]
done
[[ $(docker inspect coolify --format '{{.Image}}') == "$(cat "$b/coolify-image-id")" ]]
[[ $(docker inspect coolify-db --format '{{.Image}}') == "$(cat "$b/database-image-id")" ]]
[[ -d "$b/ssh-keys" ]]
[[ ! -e /root/.config/hookstride/recovered-coolify-ssh ]]
python3 - "$b/app-key" <<'PY'
import re,sys
from pathlib import Path
if not re.fullmatch(r"APP_KEY=base64:[A-Za-z0-9+/=]+",Path(sys.argv[1]).read_text().strip()):
    raise SystemExit("Invalid saved APP_KEY")
if len(re.findall(r"^APP_KEY=.*$",Path("/data/coolify/source/.env").read_text(),re.M))!=1:
    raise SystemExit("Unexpected target env file")
PY
# Only the fresh control plane is allowed to exist. No application workloads.
inventory=$(docker ps -a --format '{{.Names}}')
while IFS= read -r n; do
  case "$n" in coolify|coolify-db|coolify-redis|coolify-realtime|coolify-proxy|coolify-sentinel|'') ;; *) echo 'Unexpected workload; refusing restore.' >&2; exit 1;; esac
done <<< "$inventory"
docker exec -i coolify-db pg_restore --list < "$b/coolify.dmp" >/dev/null
read -rp 'Type RESTORE NEW COOLIFY to replace the new control-plane database: ' approval </dev/tty
[[ $approval == 'RESTORE NEW COOLIFY' ]]
# Stop all potential control-plane writers. Keep the database running.
for name in coolify coolify-redis coolify-realtime coolify-sentinel coolify-proxy; do
  if grep -Fxq "$name" <<< "$inventory"; then docker stop "$name" >/dev/null; fi
done
docker exec -i coolify-db pg_restore --clean --if-exists --single-transaction --exit-on-error \
  --no-owner --no-acl -U coolify -d coolify < "$b/coolify.dmp"
python3 - "$b/app-key" <<'PY'
import os,re,sys,tempfile
from pathlib import Path
path=Path("/data/coolify/source/.env")
key=Path(sys.argv[1]).read_text().strip()
if not re.fullmatch(r"APP_KEY=base64:[A-Za-z0-9+/=]+",key):
    raise SystemExit("Invalid saved APP_KEY")
text=path.read_text()
if len(re.findall(r"^APP_KEY=.*$",text,re.M))!=1:
    raise SystemExit("Unexpected target env file")
st=path.stat()
fd,tmp=tempfile.mkstemp(dir=path.parent)
try:
    with os.fdopen(fd,"w") as f:
        f.write(re.sub(r"^APP_KEY=.*$",lambda _:key,text,flags=re.M))
        f.flush();os.fsync(f.fileno())
    os.chown(tmp,st.st_uid,st.st_gid);os.chmod(tmp,0o600)
    os.replace(tmp,path)
finally:
    if os.path.exists(tmp): os.unlink(tmp)
PY
# Stage recovered keys separately; preserve the new host's SSH access.
stage=/root/.config/hookstride/recovered-coolify-ssh
[[ ! -e $stage ]]
install -d -m 700 "$stage"
cp -a "$b/ssh-keys/." "$stage/"
if [[ -f "$b/authorized_keys.reference" ]]; then
  install -m 600 "$b/authorized_keys.reference" "$stage/authorized_keys.reference"
fi
echo 'Control-plane DB restored and APP_KEY replaced. Coolify remains stopped.'
echo 'Review recovered keys, localhost mapping, remote servers and scheduled jobs before starting the version-matched control plane.'
