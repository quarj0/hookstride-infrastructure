#!/usr/bin/env bash
# Disposable CI runner only. Never use on a production server.
set -euo pipefail
[[ $(id -u) == 0 && ${GITHUB_ACTIONS:-} == true ]]
cd "$(dirname "$0")/.."
store=/var/lib/hookstride-operator-images
tag=hookstride-database-ops:verified
if [[ -e $store ]] || docker image inspect "$tag" >/dev/null 2>&1; then
  echo "Refusing existing operator image or archive store." >&2; exit 1
fi
tmp=$(mktemp -d)
image=
other=
cleanup() {
  docker image rm "$tag" >/dev/null 2>&1 || true
  [[ -z $image ]] || docker image rm "$image" >/dev/null 2>&1 || true
  [[ -z $other ]] || docker image rm "$other" >/dev/null 2>&1 || true
  rm -rf -- "$tmp" "$store"
}
trap cleanup EXIT
printf 'FROM scratch\nCOPY payload /payload\n' > "$tmp/Dockerfile"
echo reviewed > "$tmp/payload"
docker build -q -t "$tag" "$tmp"
image=$(docker image inspect --format '{{.Id}}' "$tag")
bash bootstrap/operator-image.sh archive "$image" "$tag"
bash bootstrap/operator-image.sh archive "$image" "$tag"
docker image rm "$tag"
if docker image inspect "$image" >/dev/null 2>&1; then docker image rm "$image"; fi
if docker image inspect "$image" >/dev/null 2>&1; then exit 1; fi
bash bootstrap/operator-image.sh ensure "$image" "$tag"
[[ $(docker image inspect --format '{{.Id}}' "$tag") == "$image" ]]
docker image rm "$tag"
if docker image inspect "$image" >/dev/null 2>&1; then docker image rm "$image"; fi
echo wrong > "$tmp/payload"
docker build -q -t "$tag" "$tmp"
other=$(docker image inspect --format '{{.Id}}' "$tag")
if bash bootstrap/operator-image.sh ensure "$image" "$tag"; then echo 'Unexpectedly replaced another tag'; exit 1; fi
[[ $(docker image inspect --format '{{.Id}}' "$tag") == "$other" ]]
docker image rm "$tag"
printf corrupt >> "$store/${image#sha256:}/image.tar"
if bash bootstrap/operator-image.sh ensure "$image" "$tag"; then echo 'Unexpectedly accepted corrupt archive'; exit 1; fi
if docker image inspect "$tag" >/dev/null 2>&1; then exit 1; fi
echo 'Operator image removal, exact-ID restoration, conflict and corruption checks passed.'
