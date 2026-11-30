#!/usr/bin/env bash
# A curated private directory only: no automatic filesystem-wide secret collection.
set +x
set -euo pipefail
umask 077
[[ $# == 3 && $2 == age1* && $3 == *.age ]]
src=$(realpath "$1")
out=$(realpath -m "$3")
[[ -d $src && $src != / && $out != "$src/"* && ! -e $out && ! -L $out ]]
[[ $(stat -c '%u:%a' "$src") == "$(id -u):700" ]]
bad=$(find "$src" -mindepth 1 \( ! -type f -a ! -type d -o -perm /077 \) -print -quit)
[[ -z $bad ]] || { echo 'Bundle must contain private regular files and directories only.' >&2; exit 1; }
tmp=$(mktemp "$(dirname "$out")/.sealed.XXXXXX")
trap 'rm -f -- "$tmp"' EXIT
tar --format=posix -C "$src" -cf - . | age -r "$2" -o "$tmp"
ln "$tmp" "$out"
sha256sum "$out"
