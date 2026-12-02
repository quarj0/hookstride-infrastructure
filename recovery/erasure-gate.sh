#!/usr/bin/env bash
# Explicit offline operator step; never starts application services or promotes traffic.
set +x
set -euo pipefail
umask 077
[[ $(id -u) == 0 && $# == 9 && $9 == --all-writers-fenced ]] || {
  echo 'Usage: erasure-gate.sh IMAGE_ID NETWORK PRIVATE_ENV CA_FILE DJANGO_HOST:PORT/DB GO_HOST:PORT/DB JOURNAL_HOST:PORT/DB JOURNAL_UUID --all-writers-fenced' >&2
  exit 2
}
here=$(cd "$(dirname "$0")/.." && pwd)
image=$1 network=$2 envfile=$3 ca=$4
[[ $image =~ ^sha256:[a-f0-9]{64}$ && $network =~ ^[a-zA-Z0-9][a-zA-Z0-9_.-]*$ ]]
[[ $network != host && $network != none && $network != bridge ]]
[[ -f $envfile && ! -L $envfile && $(stat -c '%u:%a' "$envfile") == 0:600 ]]
[[ -f $ca && ! -L $ca && $(stat -c '%u' "$ca") == 0 ]]
# Never source secrets or pass unrelated mail, payment or storage credentials.
python3 "$here/recovery/erasure_gate.py" validate-env "$envfile"
docker image inspect "$image" >/dev/null
docker network inspect "$network" >/dev/null
exec 9>/run/lock/hookstride-erasure-recovery.lock
flock -n 9
read -rp "Type REAPPLY $5 $6 to authorize offline erasure of these fenced stores: " confirmation </dev/tty
[[ $confirmation == "REAPPLY $5 $6" ]]
docker run --rm --network "$network" --user 10001:10001 --read-only --cap-drop ALL \
  --security-opt no-new-privileges --tmpfs /tmp:rw,noexec,nosuid,mode=0700,uid=10001,gid=10001,size=64m \
  --env-file "$envfile" -e DJANGO_DEBUG=0 -e PYTHON_DOTENV_DISABLED=1 \
  -e DJANGO_SETTINGS_MODULE=config.settings -e PYTHONPATH=/app -e HOOKSTRIDE_ACCOUNT_ERASURE_ENABLED=1 \
  -v "$ca:/run/hookstride-db/ca.crt:ro" \
  -v "$here/recovery/erasure_gate.py:/app/erasure_gate.py:ro" \
  "$image" python -B /app/erasure_gate.py reapply "$5" "$6" "$7" "$8"
echo 'Offline erasure gate passed for the specified stores. Keep writers fenced until remaining recovery checks and explicit promotion approval.'
