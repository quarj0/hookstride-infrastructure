#!/usr/bin/env bash
# Explicitly marked fresh machine; no traffic, application writes or DNS changes.
set -euo pipefail
umask 077
[[ $(id -u) == 0 && $# == 5 && $5 == --new-replacement-host ]]
here=$(cd "$(dirname "$0")/.." && pwd)
[[ ! -e /data/coolify && ! -e /root/.config/hookstride/neon-sync ]]
bash "$here/bootstrap/install-coolify.sh" "$1" "$2" --install-on-new-host
bash "$here/bootstrap/build-operator.sh" "$3" "$4"
install -d -m 700 /root/.config/hookstride
touch /root/.config/hookstride/REPLACEMENT_HOST
echo 'Base replacement host prepared. Restore control plane and database, then validate before starting application writers.'
