#!/usr/bin/env bash
# Extract only to a NEW private directory on a trusted recovery workstation.
set +x
set -euo pipefail
umask 077
[[ $# == 3 && -f $1 && -f $2 && ! -e $3 && ! -L $3 ]]
dest=$3
mkdir -m 700 "$dest"
trap 'rm -rf -- "$dest"' EXIT
# Authenticate the whole stream before extracting, using a private tmpfs.
work=$(mktemp -d /dev/shm/hookstride-secrets.XXXXXX)
trap 'rm -rf -- "$work" "$dest"' EXIT
age -d -i "$2" -o "$work/bundle.tar" "$1"
python3 - "$work/bundle.tar" "$dest" <<'PY'
import pathlib,sys,tarfile
with tarfile.open(sys.argv[1]) as t:
    for m in t.getmembers():
        p=pathlib.PurePosixPath(m.name)
        if p.is_absolute() or ".." in p.parts or not (m.isfile() or m.isdir()):
            raise SystemExit("Unsafe recovery bundle")
    t.extractall(sys.argv[2], filter="data")
PY
find "$dest" -type d -exec chmod 700 {} +
find "$dest" -type f -exec chmod 600 {} +
rm -rf -- "$work"
trap - EXIT
echo 'Recovered into a private directory. Verify and install individual secrets explicitly.'
