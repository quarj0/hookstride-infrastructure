#!/usr/bin/env bash
# Manual outage restore using the independently pinned manifest signing key.
set +x
set -euo pipefail
umask 077
[[ $# == 7 ]]
here=$(cd "$(dirname "$0")/.." && pwd)
image=$1 storage=$2 identity=$3 manifest=$4 public=$5 host=$6 db=$7
verified=$(python3 "$here/recovery/manifest.py" verify "$manifest" "$public")
readarray -t values < <(python3 -c 'import json,sys;v=json.load(sys.stdin);print(v["archive"]);print(v["sha256"])' <<< "$verified")
[[ ${#values[@]} == 2 ]]
bash "$here/recovery/restore-offsite.sh" "$image" "$storage" "$identity" "${values[0]}" "${values[1]}" "$host" "$db"
