#!/usr/bin/env bash
# Host guard only; does not start a backup, deploy Coolify or access databases.
set -euo pipefail
umask 077
dir=/root/.config/hookstride/operator-image
[[ $(id -u) == 0 && ! -L $dir && $(stat -c '%u:%a' "$dir") == 0:700 ]]
for name in image-id image-tag; do
  [[ -f "$dir/$name" && ! -L "$dir/$name" && $(stat -c '%u:%a' "$dir/$name") == 0:600 ]]
done
exec /bin/bash /opt/hookstride-infrastructure/bootstrap/operator-image.sh ensure "$(cat "$dir/image-id")" "$(cat "$dir/image-tag")"
