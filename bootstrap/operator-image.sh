#!/usr/bin/env bash
# Preserve only explicitly approved local image IDs; never pull or rebuild implicitly.
set +x
set -euo pipefail
umask 077
[[ $(id -u) == 0 && $# -ge 2 && $# -le 3 ]]
action=$1
image=$2
tag=${3:-}
[[ $image =~ ^sha256:[a-f0-9]{64}$ ]]
[[ -z $tag || $tag == hookstride-database-ops:verified || $tag =~ ^hookstride-ops:[a-f0-9]{40}$ ]]
store=/var/lib/hookstride-operator-images
[[ ! -L $store ]]
install -d -m 700 "$store"
[[ $(stat -c '%u:%a' "$store") == 0:700 ]]
exec 9>"$store/.lock"
flock -x 9
entry="$store/${image#sha256:}"
inspect() { docker image inspect --format '{{.Id}}' "$1"; }
check_archive() {
  [[ -d $entry && ! -L $entry && $(stat -c '%u:%a' "$entry") == 0:700 ]]
  for name in image.tar SHA256SUMS; do
    [[ -f "$entry/$name" && ! -L "$entry/$name" && $(stat -c '%u:%a' "$entry/$name") == 0:600 ]]
  done
  [[ $(cat "$entry/SHA256SUMS") =~ ^[a-f0-9]{64}[[:space:]][[:space:]]image\.tar$ ]]
  (cd "$entry" && sha256sum --strict --check SHA256SUMS)
}
check_tag() {
  [[ -z $tag ]] && return 0
  local actual
  if actual=$(inspect "$tag" 2>/dev/null); then
    [[ $actual == "$image" ]] || { echo 'Operator tag points to another image; refusing to overwrite.' >&2; exit 1; }
  fi
}
case "$action" in
  archive)
    [[ $(inspect "$image") == "$image" ]]
    check_tag
    if [[ -e $entry || -L $entry ]]; then
      check_archive
    else
      tmp=$(mktemp -d "$store/.archive.XXXXXX")
      trap 'rm -rf -- "$tmp"' EXIT
      docker image save "$image" -o "$tmp/image.tar"
      chmod 600 "$tmp/image.tar"
      (cd "$tmp" && sha256sum image.tar > SHA256SUMS)
      # Publish only a complete archive and checksum under one directory rename.
      mv -T "$tmp" "$entry"
      trap - EXIT
      check_archive
    fi
    ;;
  ensure)
    check_tag
    if ! actual=$(inspect "$image" 2>/dev/null); then
      check_archive
      docker image load -i "$entry/image.tar"
      actual=$(inspect "$image")
    fi
    [[ $actual == "$image" ]]
    check_tag
    if [[ -n $tag ]] && ! inspect "$tag" >/dev/null 2>&1; then
      docker image tag "$image" "$tag"
    fi
    [[ -z $tag || $(inspect "$tag") == "$image" ]]
    ;;
  *) echo 'Usage: operator-image.sh archive|ensure IMAGE_ID [APPROVED_TAG]' >&2; exit 2;;
esac
echo "Operator image $image: $action verified."
