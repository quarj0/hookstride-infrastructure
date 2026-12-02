#!/usr/bin/env bash
# Explicit opt-in; does not enable timers or alter existing backup credentials.
set -euo pipefail
umask 077
[[ $(id -u) == 0 && $# == 3 && $3 == --prepare-only ]]
here=$(cd "$(dirname "$0")/.." && pwd)
[[ $here == /opt/hookstride-infrastructure ]]
dir=/root/.config/hookstride/operator-image
unit=hookstride-operator-image
[[ $1 =~ ^sha256:[a-f0-9]{64}$ ]]
[[ $2 == hookstride-database-ops:verified || $2 =~ ^hookstride-ops:[a-f0-9]{40}$ ]]
[[ ! -e $dir && ! -L $dir && ! -e /etc/systemd/system/$unit.service && ! -e /etc/systemd/system/$unit.timer ]]
bash "$here/bootstrap/operator-image.sh" archive "$1" "$2"
bash "$here/bootstrap/operator-image.sh" ensure "$1" "$2"
install -d -m 700 "$dir"
printf '%s\n' "$1" > "$dir/image-id"
printf '%s\n' "$2" > "$dir/image-tag"
install -m 644 "$here/bootstrap/$unit.service" "/etc/systemd/system/$unit.service"
install -m 644 "$here/bootstrap/$unit.timer" "/etc/systemd/system/$unit.timer"
systemctl daemon-reload
echo 'Prepared only. Test hookstride-operator-image.service before enabling its timer.'
