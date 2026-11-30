#!/usr/bin/env bash
# Install unit files only; never enable timers or restart existing services.
set -euo pipefail
umask 077
[[ $(id -u) == 0 && $# == 2 && $2 == --prepare-only ]]
here=$(cd "$(dirname "$0")/.." && pwd)
[[ $here == /opt/hookstride-infrastructure ]]
case "$1" in
  weekly)
    dir=/root/.config/hookstride/weekly
    unit=hookstride-weekly-recovery
    source_dir=recovery
    [[ ! -e /data/coolify && ! -e /root/.config/hookstride/neon-sync ]]
    ;;
  coolify)
    dir=/root/.config/hookstride/coolify-backup
    unit=hookstride-coolify-backup
    source_dir=coolify
    ;;
  *) exit 2;;
esac
[[ ! -e "$dir" && ! -e "/etc/systemd/system/$unit.service" && ! -e "/etc/systemd/system/$unit.timer" ]]
install -d -m 700 "$dir"
install -m 644 "$here/$source_dir/$unit.service" "/etc/systemd/system/$unit.service"
install -m 644 "$here/$source_dir/$unit.timer" "/etc/systemd/system/$unit.timer"
systemctl daemon-reload
echo 'Prepared only. Populate private configuration, test service, then enable timer explicitly.'
